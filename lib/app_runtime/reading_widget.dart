import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:uuid/uuid.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/follow_updates/follow_updates_api.dart';
import 'package:venera_unified/features/history/history_image_provider.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/features/local_comics/local_comics.dart';
import 'package:venera_unified/features/sync/data_sync_controller.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_cover_store.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/favorite_item.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/history_model.dart';
import 'package:venera_unified/foundation/image_provider/base_image_provider.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/reading_widget_contract.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/routing/reading_widget_route.dart';

Future<List<LocalComic>> readingWidgetLocalComics() async {
  try {
    final comics = LocalManager().getComics(LocalSortType.timeDesc);
    final historyManager = HistoryManager();
    final readAt = [
      for (final comic in comics)
        historyManager.isInitialized
            ? historyManager
                      .find(comic.id, comic.comicType)
                      ?.time
                      .millisecondsSinceEpoch ??
                  0
            : 0,
    ];
    final indexes = List.generate(comics.length, (index) => index)
      ..sort((a, b) {
        final byReading = readAt[b].compareTo(readAt[a]);
        return byReading != 0 ? byReading : a.compareTo(b);
      });
    return [for (final index in indexes) comics[index]];
  } catch (_) {
    return [];
  }
}

/// Publishes a small native snapshot; no source credentials or remote URLs leave
/// Dart. Each refresh invalidates older thumbnail work before it can publish.
class ReadingWidgetService with WidgetsBindingObserver {
  ReadingWidgetService({
    List<Comic> Function()? recent,
    List<FavoriteItemWithUpdateInfo> Function()? following,
    FutureOr<List<LocalComic>> Function()? local,
    bool Function(Comic)? visible,
    bool Function(LocalComic)? localReadable,
    this.coverBytes,
    this.dataPathProvider,
  }) : _recent =
           recent ??
           (() => HistoryManager().isInitialized
               ? HistoryManager().getRecent()
               : const []),
       _following = following ?? readingWidgetFollowedComics,
       _local = local ?? readingWidgetLocalComics,
       _visible = visible ?? isReadingWidgetComicVisible,
       _localReadable = localReadable ?? isReadingWidgetLocalReadable;

  static final instance = ReadingWidgetService();
  final List<Comic> Function() _recent;
  final List<FavoriteItemWithUpdateInfo> Function() _following;
  final FutureOr<List<LocalComic>> Function() _local;
  final bool Function(Comic) _visible;
  final bool Function(LocalComic) _localReadable;
  final Future<Uint8List> Function(Comic)? coverBytes;
  final String Function()? dataPathProvider;
  final Map<String, String> _covers = {};
  bool _coversRestored = false;
  Timer? _timer;
  int _revision = 0;
  bool _started = false;
  DataSyncController? _sync;
  FollowUpdatesRuntime? _followUpdates;

  /// The app is in front, so the home screen and its cards are out of sight.
  bool _foreground = true;

  /// Data changed since the cards were last published.
  bool _stale = false;

  /// The lock state the cards last showed; null before the first publish.
  bool? _publishedLocked;

  void start({DataSyncController? sync, FollowUpdatesRuntime? followUpdates}) {
    if (_started ||
        !(App.isAndroid || App.isOhos || App.isIOS || App.isMacOS)) {
      return;
    }
    _started = true;
    _sync = sync;
    _followUpdates = followUpdates;
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    HistoryManager().addListener(onDataChanged);
    LocalManager().addListener(onDataChanged);
    LocalFavoritesManager().addListener(onDataChanged);
    ComicSourceManager().addListener(onDataChanged);
    SourceVisibility.instance.addListener(onDataChanged);
    appdata.settings.addListener(onDataChanged);
    ComicCoverStore.changes.addListener(onDataChanged);
    _sync?.addListener(onDataChanged);
    _followUpdates?.changes.addListener(onDataChanged);
    WidgetsBinding.instance.addObserver(this);
    onDataChanged();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    _timer?.cancel();
    _timer = null;
    HistoryManager().removeListener(onDataChanged);
    LocalManager().removeListener(onDataChanged);
    LocalFavoritesManager().removeListener(onDataChanged);
    ComicSourceManager().removeListener(onDataChanged);
    SourceVisibility.instance.removeListener(onDataChanged);
    appdata.settings.removeListener(onDataChanged);
    ComicCoverStore.changes.removeListener(onDataChanged);
    _sync?.removeListener(onDataChanged);
    _followUpdates?.changes.removeListener(onDataChanged);
    _sync = null;
    _followUpdates = null;
    WidgetsBinding.instance.removeObserver(this);
  }

  /// While the app is in front a change only marks the cards out of date;
  /// they are published once the app leaves the screen. Locking or unlocking
  /// is published immediately so private content never lingers on the launcher.
  @visibleForTesting
  void onDataChanged() {
    final locked = _isLocked();
    if (locked ? _publishedLocked != true : _publishedLocked == true) {
      _timer?.cancel();
      unawaited(refresh());
      return;
    }
    // Locked cards show nothing that could change.
    if (locked) return;
    _stale = true;
    if (_foreground) return;
    ++_revision;
    _timer?.cancel();
    _timer = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(refresh()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_foreground || !_stale) return;
    unawaited(refresh());
  }

  bool _isLocked() =>
      GlobalPreferenceStore(appdata.settings)
          .read(AppPreferences.authorizationRequired);

  Future<void> refresh({
    List<ReadingWidgetKind> kinds = ReadingWidgetKind.values,
    bool loadCovers = true,
  }) async {
    final revision = ++_revision;
    try {
      final locked = _isLocked();
      _publishedLocked = locked;
      if (ReadingWidgetKind.values.every(kinds.contains)) _stale = false;
      final localCheck = locked || !kinds.contains(ReadingWidgetKind.local)
          ? null
          : (_readableLocal(revision)..ignore());
      if (!locked) _restoreCovers();
      final followed =
          locked ||
              !kinds.any(
                (kind) =>
                    kind == ReadingWidgetKind.following ||
                    kind == ReadingWidgetKind.updates,
              )
          ? <FavoriteItemWithUpdateInfo>[]
          : _following();
      final checked = followed.fold<int>(
        0,
        (latest, item) =>
            math.max(latest, item.lastCheckTime?.millisecondsSinceEpoch ?? 0),
      );
      final updatedItems = followed.where((item) => item.hasNewUpdate).toList();
      final latestUpdated = [...updatedItems]
        ..sort((a, b) {
          final checkCmp = (b.lastCheckTime?.millisecondsSinceEpoch ?? 0)
              .compareTo(a.lastCheckTime?.millisecondsSinceEpoch ?? 0);
          if (checkCmp != 0) return checkCmp;
          final updatedCmp = (b.updateTime ?? '').compareTo(a.updateTime ?? '');
          if (updatedCmp != 0) return updatedCmp;
          return b.time.compareTo(a.time);
        });
      final collections =
          <ReadingWidgetKind, List<Comic>>{
            ReadingWidgetKind.history:
                locked || !kinds.contains(ReadingWidgetKind.history)
                ? const []
                : _recent(),
            ReadingWidgetKind.following: updatedItems,
            ReadingWidgetKind.updates: latestUpdated,
            ReadingWidgetKind.local: const [],
          }.map(
            (kind, comics) =>
                MapEntry(kind, comics.where(_visible).take(6).toList()),
          );
      String checkText(int timestamp) => timestamp == 0
          ? 'Not checked yet'.tl
          : 'Last checked: @t'.tlParams({
              't': DateTime.fromMillisecondsSinceEpoch(timestamp)
                  .toIso8601String()
                  .replaceFirst('T', ' ')
                  .substring(0, 16),
            });
      final snapshots = <ReadingWidgetKind, Map<String, Object>>{};
      for (final kind in kinds) {
        if (kind == ReadingWidgetKind.local && localCheck != null) {
          final local = await localCheck;
          if (local == null || revision != _revision) return;
          collections[kind] = local.where(_visible).take(6).toList();
        }
        final comics = collections[kind]!;
        final snapshot = <String, Object>{
          'kind': kind.name,
          'locked': locked,
          'title': switch (kind) {
            ReadingWidgetKind.history => 'Recent reading'.tl,
            ReadingWidgetKind.following => 'Follow Updates'.tl,
            ReadingWidgetKind.updates => 'Latest check'.tl,
            ReadingWidgetKind.local => 'Local comics'.tl,
          },
          'subtitle':
              !locked &&
                  (kind == ReadingWidgetKind.following ||
                      kind == ReadingWidgetKind.updates)
              ? checkText(checked)
              : '',
          'emptyText': locked
              ? 'Open Venera Unified to view comics'.tl
              : switch (kind) {
                  ReadingWidgetKind.history =>
                    'Read a comic to keep your place here.'.tl,
                  ReadingWidgetKind.following =>
                    'No unread updates. Open your follow list to check.'.tl,
                  ReadingWidgetKind.updates =>
                    checked == 0
                        ? 'Run a check to see its results here.'.tl
                        : 'The latest check found no updates.'.tl,
                  ReadingWidgetKind.local =>
                    'Import or download comics to read them here.'.tl,
                },
          'items': comics
              .map(
                (comic) => <String, Object>{
                  'id': comic.id,
                  'type': readingWidgetComicType(comic).value,
                  'title': comic.title,
                  'progress': _progress(comic),
                  'sourceName':
                      readingWidgetComicType(comic).comicSource?.name ??
                      'On this device'.tl,
                  'badge':
                      comic is FavoriteItemWithUpdateInfo && comic.hasNewUpdate
                      ? 'New updates'.tl
                      : '',
                  'pageProgress': _pageProgress(comic),
                  'coverPath': isReadingWidgetCoverMasked(comic)
                      ? ''
                      : (_covers[_coverKey(comic)] ?? ''),
                  'uri': readingWidgetComicUri(comic, kind),
                },
              )
              .toList(),
        };
        snapshots[kind] = snapshot;
        // Clear all four kinds before waiting for any cover downloads.
        await readingWidgetChannel.invokeMethod<void>(
          'update',
          jsonEncode(snapshot),
        );
        if (revision != _revision) return;
      }
      for (final kind in loadCovers ? kinds : <ReadingWidgetKind>[]) {
        final comics = collections[kind]!;
        if (comics.isEmpty) continue;
        final active =
            await readingWidgetChannel.invokeMethod<bool>(
              'hasWidgets',
              kind.name,
            ) ??
            false;
        if (revision != _revision) return;
        // Warm a compact preview so the first added card already has covers.
        final count = active ? comics.length : math.min(2, comics.length);
        final snapshot = snapshots[kind]!;
        final items = snapshot['items']! as List<Map<String, Object>>;
        var changed = false;
        for (var i = 0; i < count; i++) {
          if (revision != _revision) return;
          final comic = comics[i];
          if (isReadingWidgetCoverMasked(comic)) continue;
          final key = _coverKey(comic);
          var path = _covers[key];
          if (path == null || !File(path).existsSync()) {
            final originalCover = comic.cover;
            _covers.remove(key);
            path = await _thumbnail(comic, revision);
            if (revision != _revision) return;
            // Loading online history can resolve and replace its cover URL.
            if (path.isNotEmpty) {
              final resolvedKey = comic.cover == originalCover
                  ? key
                  : _coverKey(comic);
              _covers[resolvedKey] = path;
            }
          }
          if (items[i]['coverPath'] != path) {
            items[i]['coverPath'] = path;
            changed = true;
          }
          // The compact card only shows the first cover. Publish it before
          // slower requests can be suspended when the app goes to background.
          if (changed && (i == 0 || i == count - 1)) {
            _saveCovers();
            await readingWidgetChannel.invokeMethod<void>(
              'update',
              jsonEncode(snapshot),
            );
            if (revision != _revision) return;
            changed = false;
          }
        }
      }
      if (ReadingWidgetKind.values.every(kinds.contains)) {
        _pruneCovers(
          collections.values
              .expand((items) => items)
              .where((comic) => !isReadingWidgetCoverMasked(comic)),
        );
      }
    } on MissingPluginException {
      // Desktop and older platform hosts have no home-screen widget bridge.
    } catch (_) {
      _stale = true;
      Log.warning('Reading widget', 'Unable to update reading widgets.');
    }
  }

  Future<List<LocalComic>>? _localCheck;

  Future<List<LocalComic>?> _readableLocal(int revision) async {
    while (_localCheck != null) {
      await _localCheck!.then((_) {}, onError: (_) {});
      if (revision != _revision) return null;
    }
    final check = _localCheck = () async {
      final comics = (await _local()).where(_visible);
      final readable = <LocalComic>[];
      for (final comic in comics) {
        if (revision != _revision) break;
        if (_localReadable(comic)) {
          readable.add(comic);
          if (readable.length >= 6) break;
        }
      }
      return readable;
    }();
    try {
      return await check;
    } finally {
      if (identical(_localCheck, check)) _localCheck = null;
    }
  }

  String _progress(Comic comic) {
    if (comic is FavoriteItemWithUpdateInfo) {
      return comic.updateTime?.isNotEmpty == true
          ? comic.updateTime!
          : (comic.hasNewUpdate ? 'New updates'.tl : 'No new updates'.tl);
    }
    final history = _history(comic);
    if (history == null) return 'Start reading'.tl;
    final progress = (history.maxPage ?? 0) > 0
        ? 'Ch. @chapter · @page/@total'.tlParams({
            'chapter': math.max(1, history.ep),
            'page': history.page.clamp(1, history.maxPage!),
            'total': history.maxPage!,
          })
        : 'Ch. @chapter · p. @page'.tlParams({
            'chapter': math.max(1, history.ep),
            'page': math.max(1, history.page),
          });
    return (history.group ?? 1) > 1
        ? '${'Group @group'.tlParams({'group': history.group!})} · $progress'
        : progress;
  }

  History? _history(Comic comic) {
    if (comic is History) return comic;
    final historyManager = HistoryManager();
    return historyManager.isInitialized
        ? historyManager.find(comic.id, readingWidgetComicType(comic))
        : null;
  }

  int _pageProgress(Comic comic) {
    if (comic is FavoriteItemWithUpdateInfo) return -1;
    final history = _history(comic);
    final total = history?.maxPage ?? 0;
    if (history == null || total <= 0) return -1;
    return (history.page / total * 100).round().clamp(0, 100);
  }

  String _coverKey(Comic comic) {
    final sourceKey = readingWidgetSafeSourceKey(comic);
    return jsonEncode([
      readingWidgetComicType(comic).value,
      comic.id,
      (sourceKey == null
              ? null
              : ComicCoverStore.reference(sourceKey, comic.id)) ??
          comic.cover,
    ]);
  }

  String get _dataPath => dataPathProvider?.call() ?? App.dataPath;

  Directory get _directory =>
      Directory(FilePath.join(_dataPath, 'reading_widget_covers'));

  String get _coverIndex =>
      FilePath.join(_dataPath, 'reading_widget_covers.json');

  void _restoreCovers() {
    if (_coversRestored) return;
    _coversRestored = true;
    try {
      final saved = jsonDecode(
        File(_coverIndex).readAsStringSync(),
      ) as Map<String, dynamic>;
      final prefix = '${_directory.path}${Platform.pathSeparator}';
      for (final entry in saved.entries) {
        final path = entry.value;
        if (path is String &&
            path.startsWith(prefix) &&
            RegExp(r'^[a-zA-Z0-9-]+\.png$')
                .hasMatch(path.substring(prefix.length)) &&
            File(path).existsSync()) {
          _covers[entry.key] = path;
        }
      }
    } catch (_) {
      // Missing or damaged thumbnails can be regenerated while the app is open.
    }
  }

  void _saveCovers() {
    try {
      final target = File(_coverIndex);
      target.parent.createSync(recursive: true);
      final tmp = File('$_coverIndex.tmp');
      tmp.writeAsStringSync(jsonEncode(_covers), flush: true);
      tmp.renameSync(target.path);
    } catch (_) {
      // Index persistence failure must not break snapshot publishing.
    }
  }

  void _pruneCovers(Iterable<Comic> comics) {
    final retained = comics.map(_coverKey).toSet();
    _covers.removeWhere((key, _) => !retained.contains(key));
    _saveCovers();
    _removeUnusedCovers();
  }

  BaseImageProvider? _coverProvider(Comic comic) {
    if (comic is LocalComic) return LocalComicImageProvider(comic);
    if (comic is History) return HistoryImageProvider(comic);
    if (comic.cover.trim().isEmpty) return null;
    final sourceKey = readingWidgetSafeSourceKey(comic);
    if (sourceKey == null) return null;
    if (sourceKey == 'local') {
      final local = LocalManager().find(comic.id, ComicType.local);
      return local == null ? null : LocalComicImageProvider(local);
    }
    return CachedImageProvider(
      comic.cover,
      sourceKey: sourceKey,
      cid: comic.id,
      maxWidth: 320,
    );
  }

  Future<String> _thumbnail(Comic comic, int revision) async {
    final chunks = StreamController<ImageChunkEvent>();
    try {
      void checkCurrent() {
        if (revision != _revision) {
          throw StateError('Widget refresh superseded');
        }
      }

      Uint8List bytes;
      if (coverBytes != null) {
        bytes = await coverBytes!(comic).timeout(const Duration(seconds: 8));
      } else {
        final sourceKey = readingWidgetSafeSourceKey(comic);
        final customFile = sourceKey == null
            ? null
            : ComicCoverStore.fileForComic(sourceKey, comic.id);
        if (customFile != null && customFile.existsSync()) {
          bytes = await customFile.readAsBytes();
        } else {
          final provider = _coverProvider(comic);
          if (provider == null) return '';
          bytes = await provider
              .load(chunks, checkCurrent)
              .timeout(const Duration(seconds: 8));
        }
      }
      checkCurrent();
      ui.ImmutableBuffer? buffer;
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      ui.Image? image;
      try {
        buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final scale = math.min(
          1.0,
          math.min(240 / descriptor.width, 320 / descriptor.height),
        );
        codec = await descriptor.instantiateCodec(
          targetWidth: math.max(1, (descriptor.width * scale).round()),
          targetHeight: math.max(1, (descriptor.height * scale).round()),
        );
        image = (await codec.getNextFrame()).image;
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        checkCurrent();
        if (png == null) return '';
        final directory = _directory..createSync(recursive: true);
        final file = File(
          FilePath.join(directory.path, '${const Uuid().v4()}.png'),
        );
        file.writeAsBytesSync(
          png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
        );
        return file.path;
      } finally {
        image?.dispose();
        codec?.dispose();
        descriptor?.dispose();
        buffer?.dispose();
      }
    } catch (_) {
      return '';
    } finally {
      unawaited(chunks.close());
    }
  }

  void _removeUnusedCovers() {
    try {
      if (!_directory.existsSync()) return;
      final retained = _covers.values.toSet();
      for (final file in _directory.listSync().whereType<File>()) {
        if (!retained.contains(file.path)) file.deleteSync();
      }
    } catch (_) {
      // Thumbnail cleanup must not interrupt reading or navigation.
    }
  }
}
