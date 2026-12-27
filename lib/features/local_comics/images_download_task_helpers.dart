part of 'images_download_task.dart';

class _ImageDownloadWrapper {
  final ImagesDownloadTask task;

  final String chapter;

  final int index;

  final String image;

  final Directory saveTo;

  _ImageDownloadWrapper(
    this.task,
    this.chapter,
    this.image,
    this.saveTo,
    this.index,
  ) {
    start();
  }

  bool isComplete = false;

  String? error;
  bool canSkip = false;

  bool isCancelled = false;

  StreamIterator<ImageDownloadProgress>? _imageIterator;

  Future<void>? _activeWrite;

  Future<void>? _cancellation;
  bool _cancellationDrained = false;

  Future<void> cancel() {
    if (_cancellation != null) return _cancellation!;
    isCancelled = true;
    final waitFutures = <Future<void>>[];
    final imageIterator = _imageIterator;
    if (imageIterator != null) {
      waitFutures.add(imageIterator.cancel().then<void>((_) {}));
    }
    final activeWrite = _activeWrite;
    if (activeWrite != null) {
      waitFutures.add(activeWrite.catchError((_) {}));
    }
    return _cancellation = Future.wait(waitFutures)
        .then<void>((_) {})
        .whenComplete(() {
          _cancellationDrained = true;
          _completeWaiters();
        });
  }

  var completers = <Completer<_ImageDownloadWrapper>>[];

  void start() async {
    try {
      await task._retry!.run(_download, retryUnknown: true);
    } catch (e, s) {
      if (isCancelled) return;
      Log.error('Download', e, s);
      error = e.toString();
      canSkip = canSkipUnavailableDownloadImage(e);
      _completeWaiters();
    }
  }

  Future<void> _download() async {
    int lastBytes = 0;
    String? unsupportedReason;
    final imageIterator = StreamIterator(
      task._loadImage(image, task.source.key, task.comicId, chapter),
    );
    _imageIterator = imageIterator;
    try {
      while (await imageIterator.moveNext()) {
        final progress = imageIterator.current;
        if (isCancelled) {
          return;
        }
        task.onData(progress.currentBytes - lastBytes);
        lastBytes = progress.currentBytes;
        if (progress.imageBytes != null) {
          var bytes = progress.imageBytes!;
          // 超分（upscaleApplyToDownloads 门控，默认关；失败回退原图）。
          // 文件类型探测必须跑在超分之后（超分输出为 PNG）。
          bytes = await upscaleIfEnabled(
            bytes,
            cacheKey: 'dl:${task.comicId}:$chapter:$index:${image.hashCode}',
            enabled: GlobalPreferenceStore(
              appdata.settings,
            ).read(ReaderPreferences.upscaleApplyToDownloads),
          );
          if (isCancelled) return;
          if (bytes.isEmpty) {
            throw OperationFailure.message(
              "Downloaded image is empty",
              kind: FailureKind.unsupported,
            );
          }
          final uri = Uri.tryParse(image);
          final imagePath = uri?.path ?? image.split('?').first;
          final fallbackExtension = p.extension(imagePath);
          var fileType = detectFileType(
            bytes,
            fallbackExtension: fallbackExtension.isEmpty
                ? null
                : fallbackExtension,
          );
          var fileName = "$index${fileType.ext}";
          if (!isComicImageFileName(fileName)) {
            unsupportedReason = fileType.mime;
            continue;
          }
          // A conclusive magic number is enough; otherwise the payload
          // has to decode as an image before it may be written.
          if (!hasImageMagicNumber(bytes) &&
              !await image_processing.Image.isDecodableImage(bytes)) {
            unsupportedReason = 'undecodable';
            continue;
          }
          if (isCancelled) return;
          var file = saveTo.joinFile(fileName);
          final activeWrite = file.writeAsBytes(bytes).then<void>((_) {});
          _activeWrite = activeWrite;
          try {
            await activeWrite;
          } finally {
            if (identical(_activeWrite, activeWrite)) {
              _activeWrite = null;
            }
          }
          if (isCancelled) {
            return;
          }
          await imageIterator.cancel();
          if (isCancelled) return;
          isComplete = true;
          _completeWaiters();
          return;
        }
      }
      if (!isComplete && !isCancelled) {
        if (unsupportedReason != null) {
          throw OperationFailure.message(
            "Unsupported image data: $unsupportedReason",
            kind: FailureKind.unsupported,
          );
        }
        throw OperationFailure.message("Failed to download image");
      }
    } finally {
      // Release the failed request before a retry opens another connection.
      await imageIterator.cancel();
      if (identical(_imageIterator, imageIterator)) {
        _imageIterator = null;
      }
      if (isCancelled) {
        _completeWaiters();
      }
    }
  }

  Future<_ImageDownloadWrapper> wait() {
    if (isCancelled) {
      return _cancellation!.then((_) => this);
    }
    if (isComplete || error != null) {
      return Future.value(this);
    }
    var c = Completer<_ImageDownloadWrapper>();
    completers.add(c);
    return c.future;
  }

  void _completeWaiters() {
    if (isCancelled && !_cancellationDrained) return;
    for (var c in completers) {
      if (!c.isCompleted) {
        c.complete(this);
      }
    }
    completers.clear();
  }
}

/// Copy of the [_AsyncSemaphore] pattern in `cached_image.dart`:
/// at most [maxConcurrent] holders run [task] concurrently.
class _DownloadTaskSemaphore {
  _DownloadTaskSemaphore(this.maxConcurrent);

  final int maxConcurrent;
  int _active = 0;
  final _waiters = Queue<Completer<void>>();

  Future<T> withPermit<T>(Future<T> Function() task) async {
    if (_active >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
    }
    _active++;
    try {
      return await task();
    } finally {
      _active--;
      if (_waiters.isNotEmpty) _waiters.removeFirst().complete();
    }
  }
}

abstract mixin class _TransferSpeedMixin {
  int _bytesSinceLastSecond = 0;

  int _currentSpeed = 0;

  int get currentSpeed => _currentSpeed;

  Timer? timer;

  void onData(int length) {
    if (timer == null) return;
    if (length < 0) {
      return;
    }
    _bytesSinceLastSecond += length;
  }

  void onNextSecond(Timer t) {
    _currentSpeed = _bytesSinceLastSecond;
    _bytesSinceLastSecond = 0;
  }

  void runRecorder() {
    if (timer != null) {
      timer!.cancel();
    }
    _bytesSinceLastSecond = 0;
    timer = Timer.periodic(const Duration(seconds: 1), onNextSecond);
  }

  void stopRecorder() {
    timer?.cancel();
    timer = null;
    _currentSpeed = 0;
    _bytesSinceLastSecond = 0;
  }
}
