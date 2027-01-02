import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/cache_manager.dart';
import 'package:venera_unified/foundation/image_translation/llm_translator.dart';
import 'package:venera_unified/foundation/image_translation/translation_config.dart';
import 'package:venera_unified/foundation/image_translation/translation_models.dart';
import 'package:venera_unified/foundation/image_translation/translation_pipeline.dart';
import 'package:venera_unified/foundation/image_translation/translation_store.dart';
import 'package:venera_unified/foundation/image_translation/translation_types.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/network/app_dio.dart';

part 'translation_service_pipeline.dart';
part 'translation_service_glossary.dart';

/// Per-page translation state exposed to the reader UI for status feedback.
enum PageTranslationStatus {
  /// Not queued, not done — nothing to show.
  idle,

  /// Queued or actively being translated.
  translating,

  /// A translated page is cached and shown.
  translated,

  /// The page has no translatable text (shown as-is).
  noContent,

  /// Translation failed; the reader offers a retry.
  failed,
}

/// Result of the shared translation core [_translateToCache].
enum _TranslateOutcome {
  /// A rendered translated page was already in the cache.
  alreadyCached,

  /// A translated page was produced and written to the cache this call.
  translated,

  /// The page has no translatable text; an empty text-result was cached.
  noContent,
}

class _TranslationTask {
  _TranslationTask(
    this.cacheKey,
    this.cid,
    this.sourceKey,
    this.imageBytes,
    this.config,
    this.chapter,
    this.legacyCacheKey,
  );

  final String cacheKey;

  /// Pre-#287 transport-derived key for the same page, when the scheduling path
  /// could still address it. Lets a queued page adopt an older stored result
  /// instead of paying for OCR and a translation request again.
  final String? legacyCacheKey;

  final String cid;
  final String? sourceKey;

  /// Identifies the comic for the per-comic language lock and glossary.
  String get comicKey => '$cid@$sourceKey';

  final Uint8List imageBytes;

  /// The comic's own language pair + render mode, captured when queued so a
  /// settings change mid-queue can't translate the page with another comic's
  /// languages.
  final TranslationConfig config;
  final TranslationChapterIdentity chapter;
  final listeners = <VoidCallback>[];
}

/// Schedules page translations, caches results and notifies the reader when
/// a page is ready so it can swap the displayed image.
///
/// Two cache levels keep repeat reads free:
/// - the rendered page image (30 days, large, may be LRU-evicted), and
/// - the text-level result (regions + translations, ~KB, 90 days): when only
///   the image was evicted the page is re-rendered locally without paying
///   for OCR or another translation request.
class ImageTranslationService with ChangeNotifier {
  ImageTranslationService._();

  static final instance = ImageTranslationService._();

  static const _imageCacheDuration = 30 * 24 * 60 * 60 * 1000;

  static const _maxQueueLength = 16;

  static const _failureRetryDelay = Duration(minutes: 5);

  static const _idleReleaseDelay = Duration(seconds: 90);

  final _queue = <_TranslationTask>[];

  final _active = <_TranslationTask>{};

  /// The done/failed markers describe a *rendered* image, so they key on the
  /// rendered key (page key + render-mode token) rather than the raw page key.
  /// Two comics reading with different text-removal modes therefore keep
  /// independent markers, and a mode change addresses different entries instead
  /// of needing the whole set cleared.
  final _failures = <String, DateTime>{};

  final _completed = <String>{};

  void _notify() => notifyListeners();

  /// Last error message per failed page, for the reader's retry affordance.
  final _errors = <String, String>{};

  /// Pages known (via the text cache) to contain nothing translatable. Mode
  /// independent, so this one keys on the raw page key.
  final _noContent = <String>{};

  PageTranslationPipeline? _pipeline;

  Timer? _releaseTimer;

  bool _exiting = false;

  int _inFlightOperations = 0;

  CancelToken _exitCancelToken = CancelToken();

  Completer<void>? _idleCompleter;

  /// Whether a translated page is known to exist for [cacheKey] under [mode].
  /// Feeds the provider identity so a finished background translation produces
  /// a new provider and the visible image swaps in place.
  bool isTranslated(String cacheKey, InpaintMode mode) {
    return _completed.contains(renderedKey(cacheKey, mode));
  }

  void markTranslated(String cacheKey, InpaintMode mode) =>
      _completed.add(renderedKey(cacheKey, mode));

  /// Current per-page translation state, for the reader status badge.
  PageTranslationStatus statusOf(String cacheKey, InpaintMode mode) {
    var renderKey = renderedKey(cacheKey, mode);
    if (_completed.contains(renderKey)) return PageTranslationStatus.translated;
    if (_noContent.contains(cacheKey)) return PageTranslationStatus.noContent;
    if (_active.any(
      (t) => renderedKey(t.cacheKey, t.config.mode) == renderKey,
    )) {
      return PageTranslationStatus.translating;
    }
    if (_failures.containsKey(renderKey)) return PageTranslationStatus.failed;
    if (_queue.any(
      (t) => renderedKey(t.cacheKey, t.config.mode) == renderKey,
    )) {
      return PageTranslationStatus.translating;
    }
    return PageTranslationStatus.idle;
  }

  /// Last failure message for [cacheKey], if the page failed to translate.
  String? errorOf(String cacheKey, InpaintMode mode) =>
      _errors[renderedKey(cacheKey, mode)];

  /// Clears the failure back-off for [cacheKey] so the reader can retry it
  /// immediately instead of waiting out [_failureRetryDelay].
  void clearFailure(String cacheKey, InpaintMode mode) {
    var renderKey = renderedKey(cacheKey, mode);
    _failures.remove(renderKey);
    _errors.remove(renderKey);
  }

  /// Trims an exception to a short, single-line message for display.
  static String _briefError(Object e) {
    var text = e.toString().replaceAll('\n', ' ').trim();
    const prefix = 'Exception: ';
    if (text.startsWith(prefix)) {
      text = text.substring(prefix.length);
    }
    return text.length > 160 ? '${text.substring(0, 160)}…' : text;
  }

  /// Rendered-image cache key: the page's durable text [cacheKey] plus the
  /// render-mode token. The rendered image depends on the mode, the stored text
  /// does not — so switching modes serves a different image re-derived from the
  /// same stored text, and switching back reuses the earlier render. The token
  /// is a suffix, so the comic/chapter scope prefixes still match it for
  /// deletion.
  static String renderedKey(String cacheKey, InpaintMode mode) =>
      '$cacheKey#${mode.token}';

  /// LLM translation is network-bound, so a second page's OCR can run in the
  /// worker while the first waits for its response.
  int get _maxConcurrent => 2;

  /// Whether detection/OCR models AND the user's LLM endpoint are usable for
  /// [sourceLang]. The source language is per-comic, so readiness is too: a
  /// comic set to Korean needs the Korean model even if another comic reads fine
  /// with Japanese.
  static bool isReadyForLang(String sourceLang) {
    if (!TranslationModels.isReadyFor(sourceLang)) {
      return false;
    }
    return LlmTranslator.isConfigured;
  }

  /// Whether translation can run for one comic, using that comic's own source
  /// language.
  static bool isReadyForComic(String cid, String? sourceKey) {
    return isReadyForLang(TranslationConfig.of(cid, sourceKey).sourceLang);
  }

  /// The implicitData keys holding per-comic translation preferences: the
  /// per-comic enable switch, the learned language locks, the glossary and the
  /// blocked terms. These are serialized into the backup explicitly (they live
  /// in implicitData, which is not part of appdata.json) and merged back on
  /// import — see the export/import paths in utils/data.dart.
  static const syncedPrefKeys = [
    _enabledComicsKey,
    _comicLangsKey,
    _comicGlossaryKey,
    _blockedTermsKey,
  ];

  /// Drops the lazy in-memory caches of the per-comic preference maps so the
  /// next access re-reads implicitData. Called after an import replaces those
  /// maps underneath us — without it the service would keep serving the
  /// pre-import glossary / language locks / blocked terms.
  void reloadSyncedPrefs() {
    _comicLangs = null;
    _glossaries = null;
    _blockedTerms = null;
    notifyListeners();
  }

  /// Comics the user explicitly turned translation on for. This is a dedicated
  /// per-comic store — NOT the reader-settings channel, which falls back to a
  /// single global value when a comic has no per-comic override. Translation
  /// spends tokens, so it must never be globally "on": enabling it for one
  /// comic must not translate every other comic the user opens.
  static const _enabledComicsKey = 'imageTranslationEnabledComics';

  /// Whether the user turned translation on for this specific comic.
  static bool isEnabledForComic(String cid, String sourceKey) {
    var stored = appdata.implicitData[_enabledComicsKey];
    if (stored is! Map) return false;
    return stored['$cid@$sourceKey'] == true;
  }

  /// Stable keys for comics whose per-comic translation switch is on.
  /// The list is intentionally exposed without titles: titles and covers are
  /// not part of the preference store and are resolved by the UI when known.
  static Set<String> get enabledComicKeys {
    var stored = appdata.implicitData[_enabledComicsKey];
    if (stored is! Map) return const {};
    return stored.entries
        .where((entry) => entry.value == true)
        .map((entry) => entry.key.toString())
        .toSet();
  }

  /// Turns translation on/off for one comic only.
  static void setEnabledForComic(String cid, String sourceKey, bool enabled) {
    var stored = appdata.implicitData[_enabledComicsKey];
    var map = stored is Map
        ? Map<String, dynamic>.from(stored)
        : <String, dynamic>{};
    var comicKey = '$cid@$sourceKey';
    if (enabled) {
      map[comicKey] = true;
    } else {
      map.remove(comicKey);
    }
    appdata.implicitData[_enabledComicsKey] = map;
    appdata.writeImplicitData();
    instance.notifyListeners();
  }

  /// Whether translation should run for a comic right now (per-comic switch +
  /// usable engine for that comic's language).
  static bool enabledFor(String cid, String sourceKey) {
    return isEnabledForComic(cid, sourceKey) && isReadyForComic(cid, sourceKey);
  }

  /// Prefix covering every cached page of one comic, for that comic's own
  /// language pair. The comic/chapter identity comes BEFORE the per-image part
  /// so a whole comic — or a single chapter — can be invalidated with one prefix
  /// delete (see [CacheManager.deleteByPrefix]).
  static String comicScopePrefix(String? sourceKey, String cid) {
    final scopeKey = sourceKey ?? 'local';
    var prefix = TranslationConfig.of(cid, scopeKey).cachePrefix;
    return '$prefix$scopeKey@$cid@';
  }

  /// Prefix covering every cached page of one chapter.
  static String chapterScopePrefix(String? sourceKey, String cid, String eid) {
    return '${comicScopePrefix(sourceKey, cid)}$eid@';
  }

  static TranslationChapterIdentity chapterIdentity({
    required String cid,
    required String? sourceKey,
    required String eid,
    required TranslationConfig config,
    String comicTitle = '',
    String comicCover = '',
    String chapterTitle = '',
  }) {
    return TranslationChapterIdentity(
      scopePrefix: chapterScopePrefix(sourceKey, cid, eid),
      // unified has no foundation/source_platform.dart; 'local' matches
      // ComicType.local/sourceKey 'local' (same inline as translation_store).
      sourceKey: sourceKey ?? 'local',
      comicId: cid,
      chapterId: eid,
      sourceLang: config.sourceLang,
      targetLang: config.targetLang,
      comicTitle: comicTitle,
      comicCover: comicCover,
      chapterTitle: chapterTitle,
    );
  }

  /// Cache key of the translated variant of one page. It embeds the comic's
  /// language pair so changing that comic's languages re-translates instead of
  /// serving pages in the old language. Scope (source/comic/chapter) comes
  /// first, page identity last, so a comic or chapter forms a deletable key
  /// prefix.
  ///
  /// The last segment is the page's 1-based position in its chapter, NOT the
  /// image key. How a page's bytes are obtained changes with circumstance — a
  /// source url while reading online, an absolute `file://` path once the
  /// chapter is downloaded, a different absolute path on another device — so
  /// keying on that gave one page several identities: pages translated before a
  /// download read as untranslated after it, and stored text could never be
  /// reused across devices for a downloaded comic (#287). The ordinal is the
  /// same in every path.
  ///
  /// The page segment is terminated with `@` like every other segment, so no
  /// page's key is a prefix of another's (`p1@` vs `p10@`) — prefix-scoped
  /// counts and deletes stay exact if one is ever aimed at a single page.
  static String cacheKeyFor(
    String? sourceKey,
    String cid,
    String eid,
    int page,
  ) {
    return '${chapterScopePrefix(sourceKey, cid, eid)}p$page@';
  }

  /// The key a page was stored under before [cacheKeyFor] switched to the page
  /// ordinal. Passed alongside the current key when reading so an existing
  /// translation is still found — and moved to the stable key — as long as the
  /// caller can address it, i.e. it holds the same image key that wrote it.
  static String legacyCacheKeyFor(
    String imageKey,
    String? sourceKey,
    String cid,
    String eid,
  ) {
    return '${chapterScopePrefix(sourceKey, cid, eid)}$imageKey';
  }

  /// Stored regions for a page, adopting a legacy transport-keyed row when the
  /// stable key has none. Null means never translated, empty means "no text".
  static List<TranslatedRegion>? _storedRegions(
    String cacheKey,
    String? legacyCacheKey,
  ) {
    var regions = TranslationStore().get(cacheKey);
    if (regions != null || legacyCacheKey == null) return regions;
    return TranslationStore().adoptLegacyKey(legacyCacheKey, cacheKey);
  }

  /// Removes the rendered-image cache AND the durable stored text for every
  /// page under [scopePrefix], so the next view/pre-translate re-runs from
  /// scratch. Also clears the in-memory "done/empty/failed" markers for those
  /// keys. The store keys on the same prefix, so one call drops both levels.
  Future<int> invalidateScope(String scopePrefix) async {
    var removed = await CacheManager().deleteByPrefix(scopePrefix);
    TranslationStore().deleteByPrefix(scopePrefix);
    _completed.removeWhere((k) => k.startsWith(scopePrefix));
    _noContent.removeWhere((k) => k.startsWith(scopePrefix));
    _failures.removeWhere((k, _) => k.startsWith(scopePrefix));
    return removed;
  }

  /// Re-translates a whole comic: drops every stored page + rendered image for
  /// the current language pair AND the comic's learned glossary, so the next
  /// read / pre-translate starts clean. [eid] limits it to one chapter, in
  /// which case the glossary is kept (other chapters still rely on it).
  Future<void> retranslate(
    String cid,
    String sourceKey, {
    String? eid,
    bool clearGlossary = true,
  }) async {
    if (eid != null) {
      await invalidateScope(chapterScopePrefix(sourceKey, cid, eid));
    } else {
      await invalidateScope(comicScopePrefix(sourceKey, cid));
      if (clearGlossary) {
        _clearGlossary('$cid@$sourceKey');
      }
    }
    notifyListeners();
  }

  /// Clears every translated page across all comics: the rendered-image cache
  /// and the durable stored text both go. The learned per-comic language locks
  /// and glossaries are left intact. Returns the rendered-image count removed.
  Future<int> clearAllTranslationCache() async {
    var removed = await CacheManager().deleteByPrefix('pageTranslation@');
    TranslationStore().clearAll();
    _completed.clear();
    _noContent.clear();
    _failures.clear();
    notifyListeners();
    return removed;
  }

  Future<File?> findTranslated(String cacheKey, InpaintMode mode) {
    return CacheManager().findCache(renderedKey(cacheKey, mode));
  }

  /// Whether a fully rendered translated page (not just the text result) is
  /// already cached. Used by the pre-translation task manager to skip pages
  /// that were done in an earlier run or read online.
  Future<bool> hasRenderedPage(String cacheKey, InpaintMode mode) async {
    return await CacheManager().findCache(renderedKey(cacheKey, mode)) != null;
  }

  /// How many pages of one chapter already have a stored text result — the
  /// durable, WebDAV-synced source of truth (empty-result "no text" pages count
  /// too). This is what lets a device show a chapter as already translated after
  /// receiving another device's translations, without needing that device's
  /// (non-synced) task records. Language-pair scoped, same as every cache key.
  static int storedPageCount(
    String cid,
    String sourceKey,
    String eid, {
    String comicTitle = '',
    String comicCover = '',
    String chapterTitle = '',
  }) {
    var config = TranslationConfig.of(cid, sourceKey);
    return TranslationStore().recordExistingChapter(
      chapterIdentity(
        cid: cid,
        sourceKey: sourceKey,
        eid: eid,
        config: config,
        comicTitle: comicTitle,
        comicCover: comicCover,
        chapterTitle: chapterTitle,
      ),
    );
  }

  /// Indexed translated comics whose language pair still matches the comic's
  /// current reader settings. Older language generations remain stored, but
  /// are not presented as directly usable results for the current config.
  static List<StoredTranslationComic> get translatedComics {
    return TranslationStore().comics.where((comic) {
      var config = TranslationConfig.of(comic.comicId, comic.sourceKey);
      return comic.sourceLang == config.sourceLang &&
          comic.targetLang == config.targetLang;
    }).toList();
  }

  /// Renders a page purely from an already-stored text result — no OCR, no LLM,
  /// no models. This is what lets a device that received another device's
  /// translations over WebDAV show them even without any translation models
  /// installed: the durable [TranslationStore] rows synced across, and the
  /// renderer only needs the page bytes + regions + the app font.
  ///
  /// Returns the rendered PNG bytes when a stored result produced a visible
  /// page (and caches it), or null when there is no stored result for this page
  /// or the stored result is empty (the page has no translatable text) — in
  /// both null cases the caller should show the original image. Never triggers
  /// a translation; a page missing from the store stays untranslated here.
  Future<Uint8List?> renderStoredPage(
    String cacheKey,
    Uint8List imageBytes,
    InpaintMode mode, {
    required TranslationChapterIdentity chapter,
    String? legacyCacheKey,
  }) async {
    TranslationStore().recordExistingChapter(chapter);
    var renderKey = renderedKey(cacheKey, mode);
    var cached = await CacheManager().findCache(renderKey);
    if (cached != null) {
      _completed.add(renderKey);
      return await cached.readAsBytes();
    }
    var regions = _storedRegions(cacheKey, legacyCacheKey);
    if (regions == null) {
      // Never translated on any device that synced here; show the original.
      return null;
    }
    if (regions.isEmpty) {
      // Stored "no translatable text" result; nothing to render.
      _noContent.add(cacheKey);
      return null;
    }
    var pipeline = _pipeline ??= PageTranslationPipeline();
    var rendered = await pipeline.renderPage(imageBytes, regions, mode: mode);
    await CacheManager().writeCache(renderKey, rendered, _imageCacheDuration);
    _completed.add(renderKey);
    return rendered;
  }

  // ---------------------------------------------------------------------
  // Per-comic language lock
  // ---------------------------------------------------------------------

  /// A comic is almost always written in a single language. Once enough
  /// blocks agree, the detected language is remembered for the comic so
  /// later pages skip the multi-engine fallback chain entirely.
  static const _comicLangsKey = 'imageTranslationComicLangs';

  Map<String, String>? _comicLangs;

  // ---------------------------------------------------------------------
  // Per-comic glossary
  // ---------------------------------------------------------------------

  /// Agreed name/proper-noun translations per comic ('cid@sourceKey' ->
  /// {source term -> translation}). Sent to the LLM on every page so a
  /// character's name renders identically across pages and chapters, and
  /// grown with the terms the model reports back. Persisted so a later
  /// reading session — or the pre-translation of a different chapter —
  /// inherits the same names.
  static const _comicGlossaryKey = 'imageTranslationComicGlossary';

  /// Cap per comic. The whole table is no longer sent with every request —
  /// [GlossarySelection] narrows it to the terms on the current page — so this
  /// only bounds storage for an imported glossary. Once full, the oldest
  /// entries are dropped.
  static const _maxGlossaryEntries = 10000;

  Map<String, Map<String, String>>? _glossaries;

  // ---------------------------------------------------------------------
  // Per-comic blocked terms
  // ---------------------------------------------------------------------

  /// Source terms the user banned from a comic's glossary. Kept separate from
  /// the glossary so a deleted-and-blocked name is not silently re-learned the
  /// next time the model reports it.
  static const _blockedTermsKey = 'imageTranslationBlockedTerms';

  Map<String, Set<String>>? _blockedTerms;

  /// Evicts a provider's stale image-cache entry so the next resolve loads
  /// the translated page.
  static void evictImage(ImageProvider provider) {
    scheduleMicrotask(() {
      PaintingBinding.instance.imageCache.evict(provider);
    });
  }
}
