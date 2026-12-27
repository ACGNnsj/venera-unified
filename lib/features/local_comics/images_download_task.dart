import 'package:venera_unified/foundation/operation_failure.dart';
import 'local_chapter_storage.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/image_provider/upscale/upscale_gate.dart';
import 'dart:async';
import 'dart:collection';
import 'package:path/path.dart' as p;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:venera_unified/features/comic_storage/comic_storage.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'collection_download_hooks.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'download_task_storage.dart';
import 'local_comic_model.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/network/images.dart';
import 'package:venera_unified/foundation/extensions.dart';
import 'package:venera_unified/foundation/file_type.dart';
import 'package:venera_unified/foundation/image_processing.dart'
    as image_processing;
import 'package:venera_unified/foundation/file_interaction.dart';

import 'download_task.dart';
import 'download_directory_allocator.dart';
import 'download_retry.dart';

part 'images_download_task_resume.dart';
part 'images_download_task_helpers.dart';

class ImagesDownloadTask extends DownloadTask with _TransferSpeedMixin {
  void _notify() => notifyListeners();

  final ComicSource source;

  final String comicId;

  /// comic details. If null, the comic details will be fetched from the source.
  ComicDetails? comic;

  /// chapters to download. If null, all chapters will be downloaded.
  final List<String>? chapters;

  /// Effective chapter filter after collection placeholder expansion.
  /// Null when no expansion happened; serialised in place of [chapters] so a
  /// resumed run keeps the expanded keys.
  List<String>? _activeChapters;

  List<String>? get _filterChapters => _activeChapters ?? chapters;

  @override
  String get id => comicId;

  @override
  ComicType get comicType => ComicType(source.key.hashCode);

  String? comicTitle;

  ImagesDownloadTask({
    required DownloadTaskStorage storage,
    required this.source,
    required this.comicId,
    this.comic,
    this.chapters,
    this.comicTitle,
    bool? skipUnavailableImages,
    Stream<ImageDownloadProgress> Function(String, String)? loadThumbnail,
    ComicImageLoader? loadImage,
    Future<DownloadDirectoryAllocation> Function(String, ComicType, String)?
    allocateDirectory,
  }) : _storage = storage,
       _allocateDirectory = allocateDirectory,
       skipUnavailableImages =
           skipUnavailableImages ??
           GlobalPreferenceStore(
             appdata.settings,
           ).read(NetworkPreferences.skipUnavailableDownloadImages),
       _loadThumbnail = loadThumbnail ?? ImageDownloader.loadThumbnail,
       _loadImage = loadImage ?? ImageDownloader.loadComicImageUnwrapped;

  final Stream<ImageDownloadProgress> Function(String, String) _loadThumbnail;

  final ComicImageLoader _loadImage;

  StreamIterator<ImageDownloadProgress>? _thumbnail;

  final Future<DownloadDirectoryAllocation> Function(String, ComicType, String)?
  _allocateDirectory;

  Future<void>? _allocationFuture;

  String? _ownedOutputPath;

  final DownloadTaskStorage _storage;

  bool skipUnavailableImages;

  bool _awaitingMissingPages = false;

  @override
  bool get isAwaitingMissingPages => _awaitingMissingPages;

  @override
  void prepareMissingPageRetry() => _awaitingMissingPages = false;

  final _missingImages = <String, Set<int>>{};

  int get missingImageCount =>
      _missingImages.values.fold(0, (count, pages) => count + pages.length);

  Future<void> updateSkipUnavailableImages(bool value) async {
    skipUnavailableImages = value;
    notifyListeners();
    await _storage.saveCurrentDownloadingTasks();
  }

  _ImageDownloadWrapper _createImageTask(String chapter, int index) {
    final directory = Directory(
      comic!.chapters == null
          ? path!
          : FilePath.join(path!, localChapterDirectoryName(chapter)),
    );
    if (!directory.existsSync()) directory.createSync(recursive: true);
    return _ImageDownloadWrapper(
      this,
      chapter,
      _images![chapter]![index],
      directory,
      index,
    );
  }

  String get _progressMessage => missingImageCount == 0
      ? '$_downloadedCount/$_totalCount'
      : 'Downloaded @a/@b; missing @c images'.tlParams({
          'a': _downloadedCount,
          'b': _totalCount,
          'c': missingImageCount,
        });

  Future<bool> _retryMissingImages(int generation) async {
    // Retry only missing pages; completed files and chapter cursors stay intact.
    final missing = [
      for (final entry in _missingImages.entries)
        for (final index in entry.value) (entry.key, index),
    ];
    for (final (chapter, index) in missing) {
      final task = tasks[index] = _createImageTask(chapter, index);
      await task.wait();
      if (!_isCurrentRun(generation)) return false;
      tasks.remove(index);
      if (task.error != null) {
        if (!skipUnavailableImages || !task.canSkip) {
          _setError('Error: ${task.error}');
          return false;
        }
      } else {
        _missingImages[chapter]!.remove(index);
        if (_missingImages[chapter]!.isEmpty) _missingImages.remove(chapter);
        _downloadedCount++;
      }
      _message = _progressMessage;
      notifyListeners();
      await _storage.saveCurrentDownloadingTasks();
      if (!_isCurrentRun(generation)) return false;
    }
    return true;
  }

  Future<void> _allocateOutput() async {
    final manager = _storage;
    final allocation =
        await (_allocateDirectory ?? manager.allocateDownloadDirectory)(
          comicId,
          comicType,
          comic!.title,
        );
    final directory = allocation.directory;
    if (allocation.isNew) _ownedOutputPath = directory.path;
    if (!await directory.exists()) await directory.create();
    // Pause/resume and cancellation drain this operation before reusing or
    // cleaning its result, including a result returned after pause/cancel.
    path = directory.path;
  }

  @override
  void cancel() {
    final directoryPath = path;
    final manager = _storage;
    final removedChapters = List<String>.of(_filterChapters ?? const []);
    _stopRun();
    manager.removeTask(this);
    if (directoryPath == null &&
        _allocationFuture == null &&
        _ownedOutputPath == null) {
      return;
    }
    final stopped = _pendingStops;
    _pendingStops =
        () async {
          if (stopped != null) await stopped;
          // Registration may change while transfer cancellation is draining.
          // Query the original manager only when cleanup is ready to run.
          final cleanupPath = _ownedOutputPath ?? directoryPath ?? path;
          if (cleanupPath == null) return;
          final local = manager.find(id, comicType);
          if (local == null) {
            if (_ownedOutputPath != cleanupPath) return;
            final directory = Directory(cleanupPath);
            if (await directory.exists()) {
              await directory.delete(recursive: true);
            }
          } else if (p.equals(
            p.absolute(FilePath.join(manager.path, local.directory)),
            p.absolute(cleanupPath),
          )) {
            final removedDirectories = localChapterDirectoriesToDelete(
              removed: removedChapters,
              retained: local.downloadedChapters,
            );
            for (final directory in removedDirectories) {
              await Directory(
                FilePath.join(cleanupPath, directory),
              ).deleteIgnoreError(recursive: true);
            }
          }
          if (path == cleanupPath) path = null;
          _ownedOutputPath = null;
        }().catchError((Object error, StackTrace stack) {
          Log.error('Download', error, stack);
        });
  }

  Future<void>? _pendingStops;

  /// Drain image transfer cancellation and any directory cleanup already queued.
  @override
  Future<void> get pendingCleanup => _pendingStops ?? Future.value();

  @override
  String? get cover => _cover ?? comic?.cover;

  @override
  String get message => isAwaitingMissingPages
      ? _incompleteMessage
      : isWaitingToRetry
      ? 'Connection interrupted. Waiting to retry...'.tl
      : _message;

  String get _incompleteMessage => [
    'Waiting for missing pages. Downloaded pages are available in the local library.'
        .tl,
    _progressMessage,
    for (final entry in _missingImages.entries)
      '${comic!.chapters?.allChapters[entry.key] ?? title}: ${entry.value.map((index) => index + 1).join(', ')}',
  ].join('\n');

  DownloadRetry? _retry;

  @override
  bool get isWaitingToRetry => _isRunning && (_retry?.isWaiting ?? false);

  @override
  void retryNow() {
    if (_isRunning) _retry?.wake();
  }

  @override
  void pause() {
    if (isPaused) return;
    _message = "Paused".tl;
    _stopRun();
    notifyListeners();
  }

  void _stopRun() {
    _runGeneration++;
    _isRunning = false;
    _currentSpeed = 0;
    _retry?.cancel();
    final pending = tasks.entries
        .where((entry) => !entry.value.isComplete)
        .toList();
    final thumbnail = _thumbnail;
    _thumbnail = null;
    if (pending.isNotEmpty || thumbnail != null || _allocationFuture != null) {
      final stops = [
        ?_allocationFuture,
        if (thumbnail != null) thumbnail.cancel(),
        ?_pendingStops,
        for (final entry in pending) entry.value.cancel(),
      ];
      _pendingStops = Future.wait(stops).then<void>((_) {}).catchError((
        Object error,
        StackTrace stack,
      ) {
        Log.error('Download', error, stack);
      });
      for (final entry in pending) {
        tasks.remove(entry.key);
      }
    }
    stopRecorder();
  }

  @override
  double get progress => _totalCount == 0 ? 0 : _downloadedCount / _totalCount;

  bool _isRunning = false;

  bool _isError = false;

  String _message = "Fetching comic info...".tl;

  String? _cover;

  /// All images to download, key is chapter name
  Map<String, List<String>>? _images;

  /// Downloaded image count
  int _downloadedCount = 0;

  /// Total image count
  int _totalCount = 0;

  /// Current downloading image index
  int _index = 0;

  /// Current downloading chapter, index of [_images]
  int _chapter = 0;

  var tasks = <int, _ImageDownloadWrapper>{};

  int get _maxConcurrentTasks =>
      GlobalPreferenceStore(appdata.settings).network.downloadThreads;

  int _runGeneration = 0;

  bool _isCurrentRun(int generation) =>
      _isRunning && generation == _runGeneration;

  /// Task-level gate: at most 3 download tasks hold a running [_resume].
  /// Same [_AsyncSemaphore] pattern as `cached_image.dart`.
  static final _downloadTaskSlots = _DownloadTaskSemaphore(3);

  Future<void>? _resumeFuture;

  @visibleForTesting
  Future<void>? get debugResumeFuture => _resumeFuture;

  @override
  void resume() {
    if (_isRunning) return;
    _awaitingMissingPages = false;
    _isError = false;
    _message = "Resuming...".tl;
    _isRunning = true;
    final generation = ++_runGeneration;
    _retry = DownloadRetry(
      isActive: () => _isCurrentRun(generation),
      onWaitingChanged: () {
        if (_isCurrentRun(generation)) notifyListeners();
      },
    );
    _notify();
    _resumeFuture = _downloadTaskSlots
        .withPermit(() => _resume(generation))
        .catchError((Object error, StackTrace stack) {
          if (!_isCurrentRun(generation)) return;
          Log.error('Download', error, stack);
          // Snapshot/filesystem failures must stop prefetch and timers as well as
          // the main loop, while leaving the queued task available for retry.
          _setError('Error: $error');
        });
  }

  @override
  void onNextSecond(Timer t) {
    notifyListeners();
    super.onNextSecond(t);
  }

  void _setError(String message) {
    _stopRun();
    _isError = true;
    _message = message;
    notifyListeners();
  }

  @override
  int get speed => currentSpeed;

  @override
  String get title => comic?.title ?? comicTitle ?? "Loading...";

  @override
  Map<String, dynamic> toJson() {
    return {
      "type": "ImagesDownloadTask",
      "source": source.key,
      "comicId": comicId,
      "comic": comic?.toJson(),
      "chapters": _filterChapters,
      "path": path,
      "cover": _cover,
      "images": _images,
      "downloadedCount": _downloadedCount,
      "totalCount": _totalCount,
      "index": _index,
      "chapter": _chapter,
      "skipUnavailableImages": skipUnavailableImages,
      'awaitingMissingPages': _awaitingMissingPages,
      "missingImages": {
        for (final entry in _missingImages.entries)
          entry.key: entry.value.toList(),
      },
    };
  }

  static ImagesDownloadTask? fromJson(
    DownloadTaskStorage storage,
    Map<String, dynamic> json, {
    ComicImageLoader? loadImage,
  }) {
    if (json["type"] != "ImagesDownloadTask") {
      return null;
    }

    Map<String, List<String>>? images;
    if (json["images"] != null) {
      images = {};
      for (var entry in json["images"].entries) {
        images[entry.key] = List<String>.from(entry.value);
      }
    }

    final task =
        ImagesDownloadTask(
            storage: storage,
            loadImage: loadImage,
            source: ComicSource.find(json["source"])!,
            comicId: json["comicId"],
            skipUnavailableImages: json['skipUnavailableImages'] == true,
            comic: json["comic"] == null
                ? null
                : ComicDetails.fromJson(json["comic"]),
            chapters: ListOrNull.from(json["chapters"]),
          )
          ..path = json["path"]
          .._cover = json["cover"]
          .._images = images
          .._downloadedCount = json["downloadedCount"]
          .._totalCount = json["totalCount"]
          .._index = json["index"]
          .._chapter = json["chapter"];
    final missing = json['missingImages'];
    if (missing is Map && images != null) {
      for (final entry in missing.entries) {
        final pages = images[entry.key];
        if (pages == null || entry.value is! List) continue;
        final indices = (entry.value as List)
            .whereType<int>()
            .where((index) => index >= 0 && index < pages.length)
            .toSet();
        if (indices.isNotEmpty) {
          task._missingImages[entry.key as String] = indices;
        }
      }
    }
    task._awaitingMissingPages =
        json['awaitingMissingPages'] == true &&
        task.missingImageCount > 0 &&
        images != null &&
        task._chapter >= images.length;
    return task;
  }

  @override
  bool get isError => _isError;

  @override
  bool get isPaused => !_isRunning;

  @override
  void dispose() {
    _stopRun();
    super.dispose();
  }

  @override
  LocalComic toLocalComic() {
    return LocalComic(
      id: comic!.id,
      title: title,
      subtitle: comic!.subTitle ?? '',
      tags: comic!.tags.entries.expand((e) {
        return e.value.map((v) => "${e.key}:$v");
      }).toList(),
      directory: Directory(path!).name,
      chapters: comic!.chapters,
      cover: File(_cover!.split("file://").last).name,
      comicType: ComicType(source.key.hashCode),
      downloadedChapters:
          _filterChapters ?? comic?.chapters?.ids.toList() ?? [],
      createdAt: DateTime.now(),
      incompleteChapters: Map.unmodifiable({
        for (final entry in _missingImages.entries)
          entry.key: IncompleteChapter(
            pageCount: _images![entry.key]!.length,
            missing: entry.value,
          ),
      }),
    );
  }

  @override
  bool operator ==(Object other) {
    if (other is ImagesDownloadTask) {
      return other.comicId == comicId && other.source.key == source.key;
    }
    return false;
  }

  @override
  int get hashCode => Object.hash(comicId, source.key);
}
