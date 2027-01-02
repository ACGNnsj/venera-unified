import 'package:flutter_qjs/flutter_qjs.dart';

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/foundation/js_engine.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/res.dart';

export 'package:venera_unified/foundation/category_descriptor.dart';
export 'package:venera_unified/foundation/comic_descriptor.dart';

import 'category.dart';
import 'favorites.dart';
import 'models.dart';
import 'normalization.dart';
import 'source_mutation_failure.dart';
import 'source_comment_capabilities.dart';
import 'source_tool.dart';
import 'source_visibility.dart';
import 'source_data_storage.dart';
import 'source_parser_context.dart';
import 'types.dart';

part 'source_types.dart';
part 'source_data_edits.dart';
part 'source_data_writes.dart';

typedef ComicSourceListResolver = List<ComicSource> Function();

typedef ComicSourceResolver = ComicSource? Function(String key);

typedef ComicSourceIntKeyResolver = ComicSource? Function(int key);

typedef ComicSourceIsEmptyResolver = bool Function();

typedef ComicSourceDataSavedHandler = Future<void> Function();

ComicSourceListResolver? _comicSourceListResolver;

ComicSourceResolver? _comicSourceResolver;

ComicSourceIntKeyResolver? _comicSourceIntKeyResolver;

ComicSourceIsEmptyResolver? _comicSourceIsEmptyResolver;

ComicSourceDataSavedHandler? _comicSourceDataSavedHandler;

Future<void> _publishSourceDataSaved() {
  Future<void>? completion;
  AppDataOperations.instance.publish(() {
    completion = _comicSourceDataSavedHandler?.call();
  });
  return completion ?? Future<void>.value();
}

void configureComicSourceRegistry({
  required ComicSourceListResolver all,
  required ComicSourceResolver find,
  required ComicSourceIntKeyResolver fromIntKey,
  required ComicSourceIsEmptyResolver isEmpty,
}) {
  _comicSourceListResolver = all;
  _comicSourceResolver = find;
  _comicSourceIntKeyResolver = fromIntKey;
  _comicSourceIsEmptyResolver = isEmpty;
  // Keep the foundation type resolvers in step with this registry so display
  // code (FavoriteItem description/sourceKey) resolves names and keys even in
  // setups that configure the registry directly, without the bridge call.
  ComicType.configureSourceKeyResolver((value) => fromIntKey(value)?.key);
  ComicType.configureNameResolver((value) => fromIntKey(value)?.name);
}

void configureComicSourceDataSavedHandler(
  ComicSourceDataSavedHandler? handler,
) {
  _comicSourceDataSavedHandler = handler;
}

class ComicSource {
  final JsCallbackScope? _runtimeCallbacks;

  final SourceDataStorage _dataStorage;

  final SourceParserContext? _runtimeContext;

  JsSourceIdentity? get runtimeIdentity => _runtimeContext?.identity;

  void disposeRuntimeCallbacks() => _runtimeCallbacks?.dispose();

  static List<ComicSource> all() => _comicSourceListResolver?.call() ?? [];

  static ComicSource? find(String key) => _comicSourceResolver?.call(key);

  static ComicSource requireRuntime(String key, JsSourceIdentity identity) {
    final source = find(key);
    if (source == null || source.runtimeIdentity != identity) {
      throw StateError('Source belongs to a different runtime instance');
    }
    return source;
  }

  static ComicSource? fromIntKey(int key) {
    return _comicSourceIntKeyResolver?.call(key);
  }

  static bool get isEmpty => _comicSourceIsEmptyResolver?.call() ?? true;

  /// Name of this source.
  final String name;

  /// Identifier of this source.
  final String key;

  int get intKey {
    return key.hashCode;
  }

  /// Account config.
  final AccountConfig? account;

  /// Category data used to build a static category tags page.
  final CategoryData? categoryData;

  /// Category comics data used to build a comics page with a category tag.
  final CategoryComicsData? categoryComicsData;

  /// Favorite data used to build favorite page.
  final FavoriteData? favoriteData;

  /// Explore pages.
  final List<ExplorePageData> explorePages;

  /// Search page.
  final SearchPageData? searchPageData;

  /// Load comic info.
  final LoadComicFunc? loadComicInfo;

  /// Optional on-demand related comics loader when `loadInfo` omits `recommend`.
  final LoadRecommendationsFunc? loadRecommendations;

  final ComicThumbnailLoader? loadComicThumbnail;

  /// Load comic pages.
  final LoadComicPagesFunc? loadComicPages;

  final GetImageLoadingConfigFunc? getImageLoadingConfig;

  final GetThumbnailLoadingConfigFunc? getThumbnailLoadingConfig;

  Map<String, dynamic> _data;

  /// An immutable snapshot, including every nested map/list. Editors receive
  /// detached drafts and cannot mutate this snapshot after publication.
  Map<String, dynamic> get data => _data;

  static Map<String, dynamic> _snapshot(Map<String, dynamic> value) {
    dynamic freeze(dynamic value) => switch (value) {
      Map value => Map<String, dynamic>.unmodifiable(
        value.map((key, value) => MapEntry(key as String, freeze(value))),
      ),
      List value => List<dynamic>.unmodifiable(value.map(freeze)),
      _ => value,
    };
    return freeze(jsonDecode(jsonEncode(value))) as Map<String, dynamic>;
  }

  bool get isLogged => data["account"] != null;

  int _accountRevision = 0;

  int get accountRevision => _accountRevision;

  /// Whether the user hid this source from history and follow-up lists.
  /// Runtime setting persisted in [data]; absent means visible.
  bool get hidden => data["hidden"] == true;

  Future<void> setHidden(bool value) async {
    await editData((data) {
      if (value) {
        data["hidden"] = true;
      } else {
        data.remove("hidden");
      }
    });
    SourceVisibility.instance.notifyChanged();
  }

  /// Whether the source owning [key] is hidden. Unknown keys stay visible.
  static bool isHidden(String? key) =>
      key != null && (find(key)?.hidden ?? false);

  final String filePath;

  final String url;

  final String version;

  final CommentsLoader? commentsLoader;

  final SendCommentFunc? sendCommentFunc;

  final ChapterCommentsLoader? chapterCommentsLoader;

  final SendChapterCommentFunc? sendChapterCommentFunc;

  final SourceCommentCapabilities? commentCapabilities;

  final RegExp? idMatcher;

  final LikeOrUnlikeComicFunc? likeOrUnlikeComic;

  final VoteCommentFunc? voteCommentFunc;

  final LikeCommentFunc? likeCommentFunc;

  final Map<String, Map<String, dynamic>>? settings;

  final Map<String, Map<String, String>>? translations;

  final HandleClickTagEvent? handleClickTagEvent;

  /// Callback when a tag suggestion is selected in search.
  final TagSuggestionSelectFunc? onTagSuggestionSelected;

  final LinkHandler? linkHandler;

  final bool enableTagsSuggestions;

  final bool enableTagsTranslate;

  final StarRatingFunc? starRatingFunc;

  final ArchiveDownloader? archiveDownloader;

  Future<void> initializeRuntime() async {
    final context = _runtimeContext;
    if (context == null) return;
    await context.runCode('''(() => {
      const result = ${context.sourceExpression}.init?.();
      return result && typeof result.then === 'function'
        ? result.then(() => undefined) : undefined;
    })()''', filePath);
  }

  Future<void> loadData() async {
    _checkDataWrites();
    final path = _dataPath ??= App.dataPath;
    final epoch = _writeEpoch;
    await _trackSave(
      AppDataOperations.instance.access(() async {
        _checkDataAdmission(epoch);
        final file = File('$path/comic_source/$key.data');
        if (await file.exists()) {
          final loaded = Map<String, dynamic>.from(
            jsonDecode(await file.readAsString()),
          );
          _checkDataAdmission(epoch);
          _replaceData(loaded);
        }
      }),
    );
  }

  String? _dataPath;

  bool _hasDataOwner = false;

  int _writeEpoch = 0;

  SourceDataWriteFreeze? _writeFreeze;

  Future<void> _fileTail = Future.value();

  Future<void> _notificationTail = Future.value();

  final _acceptedSaves = <Future<void>>{};

  Future<void>? _dataCloseFuture;

  ({Object error, StackTrace stack})? _saveFailure;

  bool _stagingData = false;

  bool _stagedSave = false;

  int _stagedRevision = 0;

  bool _committingData = false;

  bool _stagedDataApplied = false;

  final _dataCleanupFailures = <SourceMutationError>[];

  String? _stagedContents;

  String? _stagingPath;

  bool _dataPublicationPending = false;

  int _dataRevision = 0;

  /// A registered source must never redirect an old instance to a new owner.
  void bindDataOwner() => _hasDataOwner = true;

  /// Synchronous JS bridges validate before editing memory, preserving their
  /// return contract. Accepted persistence owns a separate completion Future.
  void editDataSync(void Function(Map<String, dynamic>) edit) {
    AppDataOperations.instance.accessSync(() {
      _checkDataWrites();
      _applyDataEdit(edit);
      unawaited(saveData());
    });
  }

  Future<void> editData(void Function(Map<String, dynamic>) edit) {
    try {
      return prepareDataEdit(edit).save();
    } catch (error, stack) {
      return Future.error(error, stack);
    }
  }

  /// Capture the source and directory before an asynchronous UI operation.
  /// Retrying an applied draft only persists the current snapshot, so later
  /// edits survive and business callbacks are not executed again.
  SourceDataEdit prepareDataEdit(void Function(Map<String, dynamic>) edit) {
    _checkDataWrites();
    return SourceDataEdit._(
      this,
      _dataPath ??= App.dataPath,
      _writeEpoch,
      edit,
    );
  }

  /// Freeze new edits before draining admitted files. Requests still awaiting
  /// global admission are invalidated, never awaited from an exclusive owner.
  SourceDataWriteFreeze freezeDataWrites({bool captureData = false}) {
    _checkDataWrites();
    final snapshot = captureData ? jsonEncode(data) : null;
    return _writeFreeze = SourceDataWriteFreeze._(
      this,
      ++_writeEpoch,
      snapshot,
      _fileTail,
    );
  }

  /// Until commit, saveData acknowledges a captured draft, not persistence.
  /// The manager can await init without committing credentials before scripts
  /// and settings are ready. A failed pre-commit draft may be discarded.
  void stageDataWrites({Map<String, dynamic>? initialData}) =>
      AppDataOperations.instance.accessSync(() {
        _checkDataWrites();
        if (_stagingData ||
            _committingData ||
            _stagedSave ||
            _acceptedSaves.isNotEmpty) {
          throw StateError('Source data already has pending writes');
        }
        if (initialData != null) _replaceData(initialData);
        _dataPath ??= App.dataPath;
        _stagingPath = App.dataPath;
        _stagingData = true;
        _stagedDataApplied = false;
      });

  Future<void> commitDataWrites({
    bool publish = true,
    void Function(String path, String key, String contents)? beforeWrite,
  }) {
    try {
      _checkDataWrites();
      if (_committingData) {
        throw StateError('Source data commit is already running');
      }
      if (_stagingPath != null && _stagingPath != App.dataPath) {
        throw StateError('Staged source data belongs to another directory');
      }
      final path = _dataPath ??= App.dataPath;
      final epoch = _writeEpoch;
      _committingData = true;
      final writing = AppDataOperations.instance.access(() {
        _checkDataAdmission(epoch);
        final result = _fileTail.then(
          (_) => _commitStagedData(path, beforeWrite),
        );
        _fileTail = result.then<void>(
          (_) {},
          onError: (Object _, StackTrace _) {},
        );
        return result;
      });
      final settled = writing.whenComplete(() {
        _committingData = false;
      });
      return _trackSave(
        publish
            ? _publishFileWrite(
                settled.then<int?>(
                  (_) => _dataPublicationPending ? _dataRevision : null,
                ),
              )
            : settled,
      );
    } catch (error, stack) {
      final rejected = Future<void>.error(error, stack);
      unawaited(rejected.catchError((Object _, StackTrace _) {}));
      return rejected;
    }
  }

  /// Publication happens after script/settings/data commit. Its failure must
  /// not restore an old script on top of newly committed credentials.
  Future<void> publishDataWrites() => _dataPublicationPending
      ? _enqueueNotification(_dataRevision)
      : Future.value();

  Future<void> saveData() {
    try {
      _checkDataWrites();
      final path = _dataPath ??= App.dataPath;
      final contents = jsonEncode(data);
      if (_stagingData) {
        _stagedSave = true;
        _stagedContents = contents;
        _stagedRevision++;
        return Future.value();
      }
      final epoch = _writeEpoch;
      final writing = AppDataOperations.instance.access(() {
        _checkDataAdmission(epoch);
        return _enqueueFileWrite(path, contents);
      });
      // Notification may request fresh exclusive work. Release file admission
      // first and keep publication out of the file queue.
      return _trackSave(_publishFileWrite(writing));
    } catch (error, stack) {
      final rejected = Future<void>.error(error, stack);
      unawaited(rejected.catchError((Object _, StackTrace _) {}));
      return rejected;
    }
  }

  /// Retry cleanup without saving memory or replaying the original edit. A
  /// failed uncommitted write remains a save failure even after cleanup succeeds.
  Future<void> retryDataCleanup() {
    try {
      _checkDataWrites();
      final epoch = _writeEpoch;
      return _trackSave(
        AppDataOperations.instance.access(() {
          _checkDataAdmission(epoch);
          final result = _fileTail.then((_) async {
            final failures = await _retryDataCleanup();
            if (failures.isNotEmpty) {
              throw SourceMutationFailure(
                state: SourceMutationState.recoveryRequired,
                failures: failures,
              );
            }
          });
          _fileTail = result.then<void>(
            (_) {},
            onError: (Object _, StackTrace _) {},
          );
          return result;
        }),
      );
    } catch (error, stack) {
      return _trackSave(Future.error(error, stack));
    }
  }

  /// Stop new saves after the host has drained source work, then settle every
  /// accepted write and its data-change notification before releasing bindings.
  Future<void> closeDataWrites() => _dataCloseFuture ??= _closeDataWrites();

  Future<bool> reLogin() async {
    if (data["account"] == null) {
      return false;
    }
    final List accountData = data["account"];
    var res = await account!.login!(accountData[0], accountData[1]);
    if (res.error) {
      Log.error("Failed to re-login", res.errorMessage ?? "Error");
    }
    return !res.error;
  }

  /// Get settings dynamically from JavaScript source.
  /// This allows sources to use getters for dynamic settings that can change at runtime.
  JsCallbackScope createSettingsCallbackScope() =>
      _runtimeCallbacks?.fork() ?? JsCallbackScope();

  SourceTool? readTool(String settingKey, JsCallbackScope callbacks) {
    final context = _runtimeContext;
    if (context == null) return null;
    return context.consumeSynchronous(
      () => context.runOwnedCode('''(() => {
        const source = ${context.sourceExpression};
        const setting = source.settings?.[${jsonEncode(settingKey)}];
        if (setting?.type !== 'tool') return null;
        const { title, requiresLogin, load, onAction } = setting;
        if (typeof load !== 'function' ||
            (onAction != null && typeof onAction !== 'function')) return null;
        const jsonResult = async (fn, args) =>
            JSON.stringify(await fn.apply(source, args)) ?? null;
        return {
          type: 'tool',
          title,
          requiresLogin: requiresLogin === true,
          load: () => jsonResult(load, []),
          onAction: onAction == null ? null : id => jsonResult(onAction, [id]),
        };
      })()'''),
      (value) {
        if (value is! Map || !SourceTool.isSetting(value)) return null;
        if (value['requiresLogin'] == true && !isLogged) return null;
        final action = value['onAction'] as JSInvokable?;
        return SourceTool(
          value['title'] as String,
          context.retainCallback(
            value['load'] as JSInvokable,
            scope: callbacks,
          ),
          action == null
              ? null
              : context.retainCallback(action, scope: callbacks),
        );
      },
    );
  }

  Map<String, Map<String, dynamic>>? getSettingsDynamic({
    required JsCallbackScope callbacks,
  }) {
    dynamic value;
    try {
      final context = _runtimeContext;
      if (context == null) return settings;
      value = context.getValue('settings');
      return normalizeComicSourceSettings(
        value,
        retainCallback: (function) =>
            context.retainCallback(function, scope: callbacks),
      );
    } catch (e) {
      Log.error("ComicSource", "Failed to get dynamic settings: $e");
      return settings;
    } finally {
      JSRef.freeRecursive(value);
    }
  }

  ComicSource(
    this.name,
    this.key,
    this.account,
    this.categoryData,
    this.categoryComicsData,
    this.favoriteData,
    this.explorePages,
    this.searchPageData,
    this.settings,
    this.loadComicInfo,
    this.loadComicThumbnail,
    this.loadComicPages,
    this.getImageLoadingConfig,
    this.getThumbnailLoadingConfig,
    this.filePath,
    this.url,
    this.version,
    this.commentsLoader,
    this.sendCommentFunc,
    this.chapterCommentsLoader,
    this.sendChapterCommentFunc,
    this.likeOrUnlikeComic,
    this.voteCommentFunc,
    this.likeCommentFunc,
    this.idMatcher,
    this.translations,
    this.handleClickTagEvent,
    this.onTagSuggestionSelected,
    this.linkHandler,
    this.enableTagsSuggestions,
    this.enableTagsTranslate,
    this.starRatingFunc,
    this.archiveDownloader, {
    JsCallbackScope? runtimeCallbacks,
    SourceParserContext? runtimeContext,
    Map<String, dynamic> initialData = const {},
    SourceDataStorage dataStorage = const SourceDataStorage(),
    this.commentCapabilities,
    this.loadRecommendations,
  }) : _runtimeCallbacks = runtimeCallbacks,
       _runtimeContext = runtimeContext,
       _dataStorage = dataStorage,
       _data = _snapshot(initialData);
}
