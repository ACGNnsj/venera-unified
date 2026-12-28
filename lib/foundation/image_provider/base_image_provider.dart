import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' show FileSystemException;
import 'dart:math';
import 'dart:ui' as ui show Codec;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:dio/dio.dart' show CancelToken, DioException;
import 'package:venera_unified/foundation/cache_manager.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/network/request_scope.dart';
import 'package:venera_unified/network/image_loading_config.dart';
import 'package:venera_unified/network/image_http_client.dart';
import 'package:venera_unified/network/image_stream.dart';

import 'android_avif.dart';
import 'image_provider_lifecycle.dart';
import '../reader_diagnostics.dart';

part 'base_image_provider_codec.dart';

/// Metadata belongs to the cached stream, so cache hits keep the encoded size.
abstract interface class OriginalImageSize {
  Size? get originalImageSize;
}

/// Decode metadata is available before the first frame, including cache hits.
/// Consumers must not infer animation from repeated delivery of a still image.
abstract interface class ImageDecodeInfo {
  int? get frameCount;

  Object? get decodeIdentity;
}

class _ImageDimensions {
  Size? size;

  int? frameCount;

  final decodeIdentity = Object();
}

abstract class BaseImageProvider<T extends BaseImageProvider<T>>
    extends ImageProvider<T> {
  const BaseImageProvider();

  ReaderDiagnostics? get diagnostics => null;

  /// Reader pages can also opt out of retries for empty processing results.
  ValueListenable<bool>? get automaticImageRetry => null;

  static final _lifecycle = ImageProviderLifecycle();

  static Future<VoidCallback> prepareForExit() => _lifecycle.prepareForExit();

  /// Call after releasing a listener/cache reference. If another listener or
  /// cache handle still owns the stream, its work remains with that owner.
  /// Otherwise join this stream's actual loading and native frame cleanup.
  /// Visible consumers can also snapshot the current load and native frame
  /// before cache handles retire, retaining their original failures. A frame
  /// already in flight is joined without evicting a successful cache entry.
  static Future<void> waitForReleasedStream(
    ImageStream stream, {
    bool waitForCurrentFrame = false,
  }) {
    final completer = stream.completer;
    return completer is _CancellableImageStreamCompleter
        ? completer.waitForRelease(waitForCurrentFrame: waitForCurrentFrame)
        : Future.value();
  }

  @visibleForTesting
  static int get debugActiveLoadCount => _lifecycle.activeCount;

  static bool isCancellation(Object error) =>
      error is ImageProviderLoadCancelled ||
      error is RequestCancelled ||
      (error is DioException && CancelToken.isCancel(error));

  static bool isCleanupFailure(Object error) =>
      error is ImageLoadingConfigFailure ||
      error is ImageLoadingConfigCleanupFailure ||
      error is ImageHttpCleanupFailure ||
      error is ImageStreamCleanupFailure ||
      error is ImageProviderPreparationFailure;

  /// Check whether another stage may start without replacing the failure which
  /// led here with a cancellation exception. The caller retains that failure.
  static bool canRetryAfterFailure(void Function() checkStop) {
    try {
      checkStop();
      return true;
    } catch (_) {
      return false;
    }
  }

  static final Expando<Future<void>> _cancelSignals = Expando<Future<void>>();

  static final Future<void> _neverCancelSignal = Completer<void>().future;

  static Future<void> cancelSignalOf(void Function() checkStop) {
    return _cancelSignals[checkStop] ?? _neverCancelSignal;
  }

  @visibleForTesting
  static Future<void> debugWaitForRetryDelay(
    Duration duration,
    Future<void> cancelSignal,
  ) {
    return _waitForRetryDelay(duration, cancelSignal);
  }

  static Future<void> _waitForRetryDelay(
    Duration duration,
    Future<void> cancelSignal,
  ) {
    return Future.any([Future<void>.delayed(duration), cancelSignal]);
  }

  static const int maxImagePixel = 2560 * 1440;

  static const int maxSingleEdgePixel = 8192;

  int? get maxDecodeWidth => null;

  int? get maxDecodeHeight => null;

  @visibleForTesting
  TargetImageSize debugTargetSizeForImage(int width, int height) =>
      targetSizeForImage(width, height);

  @protected
  TargetImageSize targetSizeForImage(int width, int height) {
    final base = enableResize
        ? _getTargetSize(width, height)
        : TargetImageSize(width: width, height: height);
    return _applyDecodeBounds(base.width ?? width, base.height ?? height);
  }

  TargetImageSize _applyDecodeBounds(int width, int height) {
    if (width <= 0 || height <= 0) {
      return TargetImageSize(width: width, height: height);
    }
    final maxW = maxDecodeWidth;
    final maxH = maxDecodeHeight;
    var scale = 1.0;
    if (maxW != null && maxW > 0 && width > maxW) {
      scale = min(scale, maxW / width);
    }
    if (maxH != null && maxH > 0 && height > maxH) {
      scale = min(scale, maxH / height);
    }
    if (scale >= 1.0) {
      return TargetImageSize(width: width, height: height);
    }
    return TargetImageSize(
      width: max(1, (width * scale).round()),
      height: max(1, (height * scale).round()),
    );
  }

  static TargetImageSize _getTargetSize(int width, int height) {
    // ignore invalid size
    if (width <= 0 || height <= 0) {
      return TargetImageSize(width: width, height: height);
    }
    // Cap extreme-aspect strips at a safe single-edge GPU texture ceiling.
    final imageRatio = width / height;
    if (imageRatio > 2 || imageRatio < 0.5) {
      final longest = max(width, height);
      if (longest > maxSingleEdgePixel) {
        final ratio = maxSingleEdgePixel / longest;
        return TargetImageSize(
          width: max(1, (width * ratio).round()),
          height: max(1, (height * ratio).round()),
        );
      }
      return TargetImageSize(width: width, height: height);
    }
    // resize if too large
    if (width * height > maxImagePixel) {
      final ratio = sqrt(maxImagePixel / (width * height));
      return TargetImageSize(
        width: max(1, (width * ratio).round()),
        height: max(1, (height * ratio).round()),
      );
    }
    return TargetImageSize(width: width, height: height);
  }

  @override
  ImageStreamCompleter loadImage(T key, ImageDecoderCallback decode) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    final consumer = _ImageConsumer();
    final dimensions = _ImageDimensions();
    late final ImageStreamCompleter completer;
    void evictOwnedStream() {
      final cache = PaintingBinding.instance.imageCache;
      if (!cache.statusForKey(key).pending) return;
      // Only the pending branch is a read: completed/live hits can create new
      // cache handles. An uncompleted load cannot own a completed cache entry;
      // live-only streams remain with their listeners after explicit eviction.
      // A retired load's failure must not affect a same-key replacement.
      final cached = cache.putIfAbsent(
        key,
        () => throw StateError('Cached image disappeared before eviction'),
      );
      if (identical(cached, completer)) cache.evict(key);
    }

    completer = _CancellableImageStreamCompleter(
      consumer: consumer,
      dimensions: dimensions,
      codec: _loadBufferAsync(
        chunkEvents,
        decode,
        consumer,
        evictOwnedStream,
        dimensions,
      ),
      chunkEvents: chunkEvents.stream,
      scale: 1.0,
      informationCollector: () sync* {
        yield DiagnosticsProperty<ImageProvider>(
          'Image provider: $this \n Image key: $key',
          this,
          style: DiagnosticsTreeStyle.errorProperty,
        );
      },
    );
    return completer;
  }

  Future<ui.Codec> _loadBufferAsync(
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
    _ImageConsumer consumer,
    VoidCallback evictOwnedStream,
    _ImageDimensions dimensions,
  ) async {
    try {
      while (true) {
        if (_lifecycle.isHeld) {
          await _lifecycle.waitUntilReady(
            consumerCancelled: consumer.whenCancelled,
            isConsumerCancelled: () => consumer.isCancelled,
          );
        }
        consumer.check();
        final attempt = _lifecycle.tryBegin();
        if (attempt == null) continue;
        consumer.active = attempt;
        Object? failure;
        StackTrace? failureStack;
        try {
          final loading = _loadAttempt(
            chunkEvents,
            decode,
            attempt,
            dimensions,
          );
          consumer.loading = (load: loading, attempt: attempt);
          final codec = await loading;
          dimensions.frameCount = codec.frameCount;
          if (attempt.isCancelled) {
            codec.dispose();
            attempt.check();
          }
          final owned = _OwnedImageCodec(
            codec,
            consumer.recordFailure,
            diagnostics: diagnostics,
            diagnosticIdentity: hashCode,
          );
          consumer.codec = owned;
          return owned;
        } catch (error, stack) {
          if ((attempt.isCancelled && !isCancellation(error)) ||
              isCleanupFailure(error)) {
            failure = error;
            failureStack = stack;
          }
          if (!attempt.isCancelled || !isCancellation(error)) rethrow;
          consumer.check();
          // A live Flutter stream waits for explicit shutdown recovery. This
          // does not retry cancelled work while admission is held.
        } finally {
          consumer.active = null;
          if (failure != null) consumer.recordFailure(failure, failureStack!);
          attempt.finish(error: failure, stack: failureStack);
          consumer.loading = null;
        }
      }
    } catch (e, s) {
      if (isCancellation(e)) rethrow;
      scheduleMicrotask(evictOwnedStream);
      Log.error("Image Loading", e, s);
      rethrow;
    } finally {
      chunkEvents.close();
      consumer.finishLoading();
    }
  }

  Future<void> _waitForEmptyRetry(
    int attempts,
    ImageProviderLoadAttempt attempt,
  ) async {
    final automatic = automaticImageRetry;
    if (attempts >= 3 || automatic?.value == false) {
      throw _EmptyImageDataException(attempts);
    }
    final delay = Duration(milliseconds: 150 * attempts);
    if (automatic == null) {
      return _waitForRetryDelay(delay, attempt.whenCancelled);
    }

    // Remember a disable even if the user turns retries back on during the wait.
    final ready = Completer<bool>();
    final timer = Timer(delay, () => ready.complete(true));
    void stop() {
      timer.cancel();
      if (!ready.isCompleted) ready.complete(false);
    }

    automatic.addListener(stop);
    try {
      final retry = await Future.any([
        ready.future,
        attempt.whenCancelled.then((_) => false),
      ]);
      attempt.check();
      if (!retry || !automatic.value) throw _EmptyImageDataException(attempts);
    } finally {
      timer.cancel();
      automatic.removeListener(stop);
    }
  }

  Future<ui.Codec> _loadAttempt(
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
    ImageProviderLoadAttempt attempt,
    _ImageDimensions dimensions,
  ) async {
    void checkStop() => attempt.check();
    _cancelSignals[checkStop] = attempt.whenCancelled;
    int retryTime = 1;
    Uint8List? data;
    var emptyRetries = 0;
    while (data == null) {
      attempt.check();
      try {
        final loaded = await load(chunkEvents, checkStop);
        attempt.check();
        if (loaded.isEmpty) {
          await _waitForEmptyRetry(++emptyRetries, attempt);
          continue;
        }
        data = loaded;
      } catch (error) {
        if (isCancellation(error) ||
            isCleanupFailure(error) ||
            attempt.isCancelled) {
          rethrow;
        }
        if (error is _EmptyImageDataException || !retryLoadErrors) rethrow;
        if (error is FileSystemException && !retryFileSystemErrors) rethrow;
        final status = error is DioException
            ? error.response?.statusCode
            : null;
        if (status == 403 ||
            status == 404 ||
            error.toString().contains('Invalid Status Code: 404') ||
            error.toString().contains('Invalid Status Code: 403')) {
          rethrow;
        }
        if (error.toString().contains('handshake')) rethrow;
        retryTime <<= 1;
        if (retryTime > (1 << 3)) rethrow;
        await _waitForRetryDelay(
          Duration(seconds: retryTime),
          attempt.whenCancelled,
        );
      }
    }
    attempt.check();
    final bytes = data;
    final diagnostic = diagnostics?.beginImageSpan(
      hashCode,
      ReaderDiagnosticStage.codecInitWait,
    );
    try {
      TargetImageSize resolveTargetSize(int width, int height) {
        dimensions.size = Size(width.toDouble(), height.toDouble());
        return targetSizeForImage(width, height);
      }

      final androidAvifCodec = await decodeAndroidAvifOffUiThread(
        bytes,
        getTargetSize: resolveTargetSize,
        isCancelled: () => attempt.isCancelled,
        enableResize: enableResize,
        maxWidth: maxDecodeWidth,
        maxHeight: maxDecodeHeight,
        pixelBudget: decodePixelBudgetLimit,
      );
      if (attempt.isCancelled) {
        androidAvifCodec?.dispose();
        attempt.check();
      }
      if (androidAvifCodec != null) {
        diagnostic?.finish(bytes: bytes.length);
        return androidAvifCodec;
      }
      final buffer = await ImmutableBuffer.fromUint8List(bytes);
      if (attempt.isCancelled) {
        buffer.dispose();
        attempt.check();
      }
      // Flutter's decoder takes ownership on invocation. Only a buffer which
      // never reaches decode above belongs to this provider for disposal.
      final codec = await decode(buffer, getTargetSize: resolveTargetSize);
      diagnostic?.finish(bytes: bytes.length);
      return codec;
    } catch (error) {
      diagnostic?.finish(success: false);
      if (attempt.isCancelled || isCancellation(error)) rethrow;
      await CacheManager().delete(key);
      if (bytes.length < 2 * 1024) {
        try {
          var text = const Utf8Codec(
            allowMalformed: false,
          ).decoder.convert(bytes);
          throw Exception('Expected image data, but got text: $text');
        } catch (_) {
          // Invalid bytes keep their original decoder failure.
        }
      }
      rethrow;
    }
  }

  Future<Uint8List> load(
    StreamController<ImageChunkEvent> chunkEvents,
    void Function() checkStop,
  );

  String get key;

  @override
  bool operator ==(Object other) {
    return other is BaseImageProvider<T> &&
        key == other.key &&
        maxDecodeWidth == other.maxDecodeWidth &&
        maxDecodeHeight == other.maxDecodeHeight;
  }

  @override
  int get hashCode => Object.hash(key, maxDecodeWidth, maxDecodeHeight);

  @override
  String toString() {
    return "$runtimeType($key)";
  }

  bool get enableResize => false;

  @protected
  int? get decodePixelBudgetLimit => null;

  /// A reader page owns its backoff so it can offer an immediate manual retry.
  bool get retryLoadErrors => true;

  bool get retryFileSystemErrors => true;
}

class _EmptyImageDataException implements Exception {
  const _EmptyImageDataException(this.attempts);
  final int attempts;

  @override
  String toString() => attempts == 1
      ? 'Empty image data'
      : 'Empty image data after $attempts attempts';
}

typedef _ImageLoadRequest = ({
  Future<ui.Codec> load,
  ImageProviderLoadAttempt attempt,
});

class _ImageConsumer {
  final _cancelled = Completer<void>();

  final _loadingDone = Completer<void>();

  final _failures = <({Object error, StackTrace stack})>[];

  Future<void>? _cleanup;

  ImageProviderLoadAttempt? active;

  _ImageLoadRequest? loading;

  _OwnedImageCodec? codec;

  bool get isCancelled => _cancelled.isCompleted;

  Future<void> get whenCancelled => _cancelled.future;

  void recordFailure(Object error, StackTrace stack) {
    if (_failures.any((failure) => identical(failure.error, error))) return;
    _failures.add((error: error, stack: stack));
  }

  void finishLoading() => _loadingDone.complete();

  Future<void> joinCleanup() => _cleanup ??= _joinCleanup();

  Future<void> joinCurrentLoad(_ImageLoadRequest loading) =>
      _joinReleasedImageWork([
        loading.load.then<void>((_) {}),
        loading.attempt.done,
      ]);

  Future<void> _joinCleanup() async {
    await _loadingDone.future;
    await codec?.closed;
    for (final failure in _failures) {
      BaseImageProvider._lifecycle.consumeCleanupFailure(
        failure.error,
        failure.stack,
      );
    }
    if (_failures.isNotEmpty) throw ImageProviderPreparationFailure(_failures);
  }

  void check() {
    if (isCancelled) throw const ImageProviderLoadCancelled();
  }

  void cancel() {
    if (isCancelled) return;
    _cancelled.complete();
    active?.cancel();
    codec?.dispose();
  }
}

typedef _NativeImageFrame = ({
  Future<FrameInfo> frame,
  ImageProviderLoadAttempt attempt,
});
