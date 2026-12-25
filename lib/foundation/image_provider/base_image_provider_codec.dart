part of 'base_image_provider.dart';

/// Flutter owns animation scheduling; this adapter owns each native frame
/// request until its image is handed to Flutter or discarded after cancellation.
class _OwnedImageCodec implements ui.Codec {
  _OwnedImageCodec(
    ui.Codec raw,
    void Function(Object, StackTrace) recordFailure, {
    this.diagnostics,
    required this.diagnosticIdentity,
  }) : _raw = raw,
       _recordFailure = recordFailure,
       frameCount = raw.frameCount,
       repetitionCount = raw.repetitionCount;

  final ui.Codec _raw;
  final ReaderDiagnostics? diagnostics;
  final int diagnosticIdentity;
  bool _firstDecodeMeasured = false;
  final void Function(Object, StackTrace) _recordFailure;
  final _closed = Completer<void>();
  Future<void> get closed => _closed.future;
  @override
  final int frameCount;
  @override
  final int repetitionCount;
  final _cancelled = Completer<void>();
  final _requests = Queue<Completer<FrameInfo>>();
  ImageProviderLoadAttempt? _active;
  _NativeImageFrame? _nativeFrame;
  FrameInfo? _pendingFrame;
  bool _working = false;
  bool _rawDisposed = false;
  bool get _disposed => _cancelled.isCompleted;

  Future<void> waitForCurrentFrame(_NativeImageFrame frame) async {
    // The Flutter request can remain queued behind a reversible global hold
    // after native decoding has finished. Join only this original native call
    // and its finally block; neither its eventual delivery nor another frame.
    await _joinReleasedImageWork([
      frame.frame.then<void>((_) {}),
      frame.attempt.done,
    ]);
  }

  @override
  Future<FrameInfo> getNextFrame() {
    // Completing synchronously transfers the frame to an already waiting
    // MultiFrameImageStreamCompleter before the attempt is marked drained.
    final completion = Completer<FrameInfo>.sync();
    _requests.add(completion);
    if (!_working) unawaited(_drainRequests());
    return completion.future;
  }

  Future<void> _drainRequests() async {
    _working = true;
    try {
      while (_requests.isNotEmpty) {
        await _readFrame(_requests.removeFirst());
      }
    } finally {
      _working = false;
      _completeClose();
    }
  }

  Future<void> _readFrame(Completer<FrameInfo> completion) async {
    while (true) {
      try {
        await BaseImageProvider._lifecycle.waitUntilReady(
          consumerCancelled: _cancelled.future,
          isConsumerCancelled: () => _disposed,
        );
      } catch (error, stack) {
        completion.completeError(error, stack);
        return;
      }
      final attempt = BaseImageProvider._lifecycle.tryBegin();
      if (attempt == null) continue;
      _active = attempt;
      FrameInfo? frame;
      Object? error;
      StackTrace? stack;
      void recordFailure(Object failure, StackTrace failureStack) {
        if (error == null || BaseImageProvider.isCancellation(error!)) {
          error = failure;
          stack = failureStack;
        } else {
          error = ImageProviderPreparationFailure([
            (error: error!, stack: stack!),
            (error: failure, stack: failureStack),
          ]);
        }
      }

      try {
        frame = _pendingFrame;
        _pendingFrame = null;
        if (frame == null) {
          final diagnostic = !_firstDecodeMeasured
              ? diagnostics?.beginImageSpan(
                  diagnosticIdentity,
                  ReaderDiagnosticStage.firstDecodeWait,
                )
              : null;
          _firstDecodeMeasured = true;
          try {
            final native = _raw.getNextFrame();
            _nativeFrame = (frame: native, attempt: attempt);
            frame = await native;
            diagnostic?.finish(
              width: frame.image.width,
              height: frame.image.height,
            );
          } catch (_) {
            diagnostic?.finish(success: false);
            rethrow;
          }
        }
        if (attempt.isCancelled && !_disposed) {
          // Native decode has finished, but a reversible hold must preserve
          // frame order. This static image is owned here until recovery or
          // final disposal, without keeping any native work active.
          _pendingFrame = frame;
          frame = null;
        }
        attempt.check();
        final delivered = frame;
        frame = null;
        completion.complete(delivered);
      } catch (failure, failureStack) {
        recordFailure(failure, failureStack);
      } finally {
        if (frame != null) {
          try {
            frame.image.dispose();
          } catch (failure, failureStack) {
            recordFailure(failure, failureStack);
          }
        }
        if (_disposed) {
          try {
            _disposeResources();
          } catch (failure, failureStack) {
            recordFailure(failure, failureStack);
          }
        }
        _active = null;
        final failedCleanup =
            attempt.isCancelled &&
            error != null &&
            !BaseImageProvider.isCancellation(error!);
        if (failedCleanup) _recordFailure(error!, stack!);
        attempt.finish(
          error: failedCleanup ? error : null,
          stack: failedCleanup ? stack : null,
        );
        if (identical(_nativeFrame?.attempt, attempt)) _nativeFrame = null;
      }
      if (completion.isCompleted) {
        if (error != null && !BaseImageProvider.isCancellation(error!)) {
          Log.error('Image decoding cleanup', error!, stack);
        }
        return;
      }
      if (attempt.isCancelled &&
          error != null &&
          BaseImageProvider.isCancellation(error!) &&
          !_disposed) {
        continue;
      }
      completion.completeError(error!, stack);
      return;
    }
  }

  void _disposeResources() {
    final failures = <({Object error, StackTrace stack})>[];
    final pending = _pendingFrame;
    _pendingFrame = null;
    try {
      pending?.image.dispose();
    } catch (error, stack) {
      failures.add((error: error, stack: stack));
    }
    if (!_rawDisposed) {
      _rawDisposed = true;
      try {
        _raw.dispose();
      } catch (error, stack) {
        failures.add((error: error, stack: stack));
      }
    }
    if (failures.isNotEmpty) throw ImageProviderPreparationFailure(failures);
  }

  @override
  void dispose() {
    if (_disposed) return;
    _cancelled.complete();
    final active = _active;
    if (active != null) {
      active.cancel();
    } else {
      try {
        _disposeResources();
      } catch (error, stack) {
        _recordFailure(error, stack);
        BaseImageProvider._lifecycle.recordCleanupFailure(error, stack);
        rethrow;
      } finally {
        _completeClose();
      }
    }
  }

  void _completeClose() {
    if (_disposed && !_working && !_closed.isCompleted) _closed.complete();
  }
}

Future<void> _joinReleasedImageWork(Iterable<Future<void>> work) async {
  final failures = <({Object error, StackTrace stack})>[];
  final seen = Set<Object>.identity();
  void record(Object error, StackTrace stack) {
    BaseImageProvider._lifecycle.consumeCleanupFailure(error, stack);
    if (error is ImageProviderPreparationFailure) {
      for (final failure in error.failures) {
        record(failure.error, failure.stack);
      }
    } else if (!BaseImageProvider.isCancellation(error) && seen.add(error)) {
      failures.add((error: error, stack: stack));
    }
  }

  await Future.wait([for (final future in work) future.catchError(record)]);
  if (failures.isNotEmpty) throw ImageProviderPreparationFailure(failures);
}

/// Cancellation is expected after the final consumer releases an image.
class _CancellableImageStreamCompleter extends MultiFrameImageStreamCompleter
    implements OriginalImageSize, ImageDecodeInfo {
  _CancellableImageStreamCompleter({
    required _ImageConsumer consumer,
    required _ImageDimensions dimensions,
    required super.codec,
    required super.chunkEvents,
    required super.scale,
    super.informationCollector,
  }) : _consumer = consumer,
       _dimensions = dimensions {
    _unlisten = BaseImageProvider._lifecycle.listen(
      hold: () {},
      resume: _resumeImage,
    );
  }

  final _ImageConsumer _consumer;
  final _ImageDimensions _dimensions;
  @override
  Size? get originalImageSize => _dimensions.size;
  @override
  int? get frameCount => _dimensions.frameCount;
  @override
  Object get decodeIdentity => _dimensions.decodeIdentity;
  late final VoidCallback _unlisten;
  ImageInfo? _heldImage;
  bool _disposed = false;

  Future<void> waitForRelease({bool waitForCurrentFrame = false}) async {
    final codec = _consumer.codec;
    // Snapshot before the post-frame wait, including failures which settle
    // before cache handles are retired. A later animation request is not ours.
    final loading = waitForCurrentFrame ? _consumer.loading : null;
    final native = waitForCurrentFrame ? codec?._nativeFrame : null;
    if (!_disposed && !hasListeners) {
      // ImageCache releases retired live/cache handles after the frame. A fresh
      // callback checks after those releases, including when endOfFrame already
      // exists. Remaining handles then belong to other consumers or the cache.
      final released = Completer<void>();
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => released.complete(),
      );
      SchedulerBinding.instance.ensureVisualUpdate();
      await released.future;
    }
    await _joinReleasedImageWork([
      if (_disposed) _consumer.joinCleanup(),
      if (loading != null && !hasListeners) _consumer.joinCurrentLoad(loading),
      if (native != null && !hasListeners) codec!.waitForCurrentFrame(native),
    ]);
  }

  @override
  void setImage(ImageInfo image) {
    if (_disposed) {
      image.dispose();
      return;
    }
    _heldImage?.dispose();
    _heldImage = null;
    if (BaseImageProvider._lifecycle.isHeld) {
      _heldImage = image;
    } else {
      super.setImage(image);
    }
  }

  void _resumeImage() {
    if (BaseImageProvider._lifecycle.isHeld) return;
    final image = _heldImage;
    if (image == null) return;
    _heldImage = null;
    if (_disposed) {
      image.dispose();
    } else {
      super.setImage(image);
    }
  }

  @override
  void onDisposed() {
    _disposed = true;
    final failures = <({Object error, StackTrace stack})>[];
    try {
      _consumer.cancel();
    } catch (error, stack) {
      // The codec has registered its failed cleanup with the lifecycle. Do not
      // interrupt Flutter's own subscription/codec cleanup after this hook.
      failures.add((error: error, stack: stack));
      _consumer.recordFailure(error, stack);
    } finally {
      _unlisten();
      final heldImage = _heldImage;
      _heldImage = null;
      try {
        heldImage?.dispose();
      } catch (error, stack) {
        BaseImageProvider._lifecycle.recordCleanupFailure(error, stack);
        _consumer.recordFailure(error, stack);
        failures.add((error: error, stack: stack));
      }
      super.onDisposed();
    }
    for (final failure in failures) {
      Log.error('Disposed image cleanup', failure.error, failure.stack);
    }
  }

  @override
  void reportError({
    DiagnosticsNode? context,
    required Object exception,
    StackTrace? stack,
    InformationCollector? informationCollector,
    bool silent = false,
  }) {
    if (BaseImageProvider.isCancellation(exception)) return;
    if (_disposed) {
      Log.error('Disposed image cleanup', exception, stack);
      return;
    }
    super.reportError(
      context: context,
      exception: exception,
      stack: stack,
      informationCollector: informationCollector,
      silent: silent,
    );
  }
}
