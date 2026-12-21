import 'dart:async' show unawaited;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:venera_unified/features/reader/reader_tap_scope.dart';
import 'package:venera_unified/features/reader/image_position.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_provider/base_image_provider.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/features/reader/display_image_provider.dart';
import 'package:venera_unified/foundation/image_provider/reader_image.dart';
import 'package:venera_unified/foundation/image_size_probe.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'image_dimensions.dart';
import 'anime4k_shader.dart';
import 'auto_reading.dart';
import 'white_border_crop.dart';

class ComicImage extends StatefulWidget {
  /// Modified from flutter Image
  ComicImage({
    required ImageProvider image,
    super.key,
    double scale = 1.0,
    this.semanticLabel,
    this.excludeFromSemantics = false,
    this.width,
    this.height,
    this.color,
    this.opacity,
    this.colorBlendMode,
    this.fit,
    this.alignment = Alignment.center,
    this.repeat = ImageRepeat.noRepeat,
    this.centerSlice,
    this.matchTextDirection = false,
    this.gaplessPlayback = false,
    this.filterQuality = FilterQuality.medium,
    this.isAntiAlias = false,
    this.splitWideImage = false,
    this.splitWideImageInvert = false,
    this.showImageDimensions = false,
    this.whiteBorderCrop,
    this.cropIdentity,
    Map<String, String>? headers,
    int? cacheWidth,
    int? cacheHeight,
    this.onInit,
    this.onDispose,
    this.onSizeKnown,
    this.onLoadSettled,
  }) : image = ResizeImage.resizeIfNeeded(cacheWidth, cacheHeight, image),
       assert(cacheWidth == null || cacheWidth > 0),
       assert(cacheHeight == null || cacheHeight > 0);

  final ImageProvider image;

  final String? semanticLabel;

  final bool excludeFromSemantics;

  final double? width;

  final double? height;

  final bool gaplessPlayback;

  final bool matchTextDirection;

  final Rect? centerSlice;

  final ImageRepeat repeat;

  final AlignmentGeometry alignment;

  final BoxFit? fit;

  final BlendMode? colorBlendMode;

  final FilterQuality filterQuality;

  final Animation<double>? opacity;

  final Color? color;

  final bool isAntiAlias;

  final bool splitWideImage;

  final bool splitWideImageInvert;
  final bool showImageDimensions;
  final ReaderWhiteBorderCrop? whiteBorderCrop;
  final Object? cropIdentity;

  final void Function(State<ComicImage> state)? onInit;

  final void Function(State<ComicImage> state)? onDispose;

  /// Called when this page's real size becomes known (header probe or
  /// decoded frame), so scroll selection can recompute without a scroll.
  final void Function()? onSizeKnown;

  /// Called when a loading image receives its first frame or fails.
  final VoidCallback? onLoadSettled;

  static void clear() => ComicImageState.clear();

  @override
  State<ComicImage> createState() => ComicImageState();
}

@visibleForTesting
bool shouldSplitWideImage(Size imageSize) => imageSize.width > imageSize.height;

@visibleForTesting
Size splitWideImageDisplaySize(Size imageSize) {
  if (!shouldSplitWideImage(imageSize)) {
    return imageSize;
  }
  return Size(imageSize.width / 2, imageSize.height * 2);
}

@visibleForTesting
List<Rect> splitWideImageSourceRects(Size imageSize, {required bool invert}) {
  return [
    for (final slice in splitWideImageSlices(invert: invert))
      Rect.fromLTWH(
        imageSize.width * slice.sourceLeft,
        0,
        imageSize.width * slice.sourceWidth,
        imageSize.height,
      ),
  ];
}

class ComicImageState extends State<ComicImage> with WidgetsBindingObserver {
  ImageStream? _imageStream;
  ImageInfo? _imageInfo;
  ui.Image? _bakedImage;
  int _bakeToken = 0;
  ImageChunkEvent? _loadingProgress;
  ImageChunkEvent? _pendingProgress;
  int? _progressFrame;
  bool _isListeningToStream = false;
  late bool _invertColors;
  int? _frameNumber;
  bool _wasSynchronouslyLoaded = false;
  late DisposableBuildContext<State<ComicImage>> _scrollAwareContext;
  Object? _lastException;
  ImageStreamCompleterHandle? _completerHandle;
  ui.Rect? _cropRect;
  int _cropGeneration = 0;
  bool _cropPending = false;

  AutoReadingImageState get autoReadingImageState => _lastException != null
      ? AutoReadingImageState.failed
      : _imageInfo != null && _frameNumber != null
      ? AutoReadingImageState.ready
      : AutoReadingImageState.loading;

  bool get readyForAutoReading =>
      autoReadingImageState == AutoReadingImageState.ready;

  /// True once this page's real aspect ratio is known, whether from the
  /// header probe or from a decoded frame. Scroll selection recomputes
  /// when this flips while the page is still loading.
  bool get hasKnownImageSize =>
      _imageInfo != null || _cache.containsKey(widget.image.hashCode);

  bool get visibleInReader {
    if (!mounted) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    final screen = Offset.zero & MediaQuery.sizeOf(context);
    final visible = bounds.intersect(screen);
    return visible.width > 1 && visible.height > 1;
  }

  static final Map<int, Size> _cache = {};

  // Sizes probed from image headers (ImageSizeProbe) for keys whose decode
  // has not happened yet this session. Written into [_cache] on arrival, so
  // build() only ever reads [_cache]. Failures are remembered and never
  // retried; a probed size is an estimate until the real decode overwrites
  // it (build() already does that when _imageInfo != null).
  static final Set<int> _probePending = {};
  static final Set<int> _probeFailed = {};

  static void clear() {
    _cache.clear();
    _probePending.clear();
    _probeFailed.clear();
  }

  /// The (url, headers) a header probe can use for [provider], or null when
  /// the provider does not expose a fetchable URL (e.g. ResizeImage wrappers
  /// are unwrapped by the caller via ResizeImage.imageProvider).
  static ({String url, Map<String, String>? headers})? _probeSourceFor(
    ImageProvider provider,
  ) {
    var inner = provider is ResizeImage ? provider.imageProvider : provider;
    if (inner is ReaderDisplayImageProvider) {
      inner = inner.image;
    }
    if (inner is CachedImageProvider) {
      return (url: inner.url, headers: inner.headers);
    }
    if (inner is ReaderImageProvider) {
      return (url: inner.imageKey, headers: null);
    }
    return null;
  }

  void _scheduleSizeProbe() {
    final key = widget.image.hashCode;
    if (_cache.containsKey(key) ||
        _probePending.contains(key) ||
        _probeFailed.contains(key)) {
      return;
    }
    final source = _probeSourceFor(widget.image);
    if (source == null) {
      _probeFailed.add(key);
      return;
    }
    _probePending.add(key);
    unawaited(
      ImageSizeProbe.probe(source.url, headers: source.headers).then((size) {
        _probePending.remove(key);
        if (size == null) {
          _probeFailed.add(key);
          return;
        }
        // ponytail: decoded size overwrites this on frame arrival; no
        // invalidation needed since this widget rebuilds on its own stream.
        _cache[key] = size;
        if (mounted && widget.image.hashCode == key) {
          setState(() {});
          // The placeholder just changed height: let scroll selection
          // recompute under the real aspect ratio instead of waiting for
          // the decode (or for a scroll that may never come).
          widget.onSizeKnown?.call();
        }
      }),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scrollAwareContext = DisposableBuildContext<State<ComicImage>>(this);
    widget.whiteBorderCrop?.addListener(_requestCrop);
    widget.onInit?.call(this);
  }

  @override
  void dispose() {
    assert(_imageStream != null);
    _cancelProgressUpdate();
    WidgetsBinding.instance.removeObserver(this);
    _stopListeningToStream();
    _completerHandle?.dispose();
    _scrollAwareContext.dispose();
    widget.whiteBorderCrop?.removeListener(_requestCrop);
    _cropGeneration++;
    _replaceImage(info: null);
    widget.onDispose?.call(this);
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    _updateInvertColors();
    _scheduleSizeProbe();
    _resolveImage();

    if (TickerMode.valuesOf(context).enabled) {
      _listenToStream();
    } else {
      _stopListeningToStream(keepStreamAlive: true);
    }

    super.didChangeDependencies();
  }

  @override
  void didUpdateWidget(ComicImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.image != oldWidget.image) {
      _resolveImage();
    }
    if (widget.whiteBorderCrop != oldWidget.whiteBorderCrop ||
        widget.cropIdentity != oldWidget.cropIdentity) {
      oldWidget.whiteBorderCrop?.removeListener(_requestCrop);
      widget.whiteBorderCrop?.addListener(_requestCrop);
      _cropGeneration++;
      _cropPending = false;
      _cropRect = null;
      _requestCrop();
    }
  }

  @override
  void didChangeAccessibilityFeatures() {
    super.didChangeAccessibilityFeatures();
    setState(() {
      _updateInvertColors();
    });
  }

  @override
  void reassemble() {
    _resolveImage(); // in case the image cache was flushed
    super.reassemble();
  }

  bool containsPoint(Offset point) {
    if (!mounted) {
      return false;
    }
    var renderBox = context.findRenderObject() as RenderBox;
    var localPoint = renderBox.globalToLocal(point);
    return renderBox.paintBounds.contains(localPoint);
  }

  void _updateInvertColors() {
    _invertColors =
        MediaQuery.maybeInvertColorsOf(context) ??
        SemanticsBinding.instance.accessibilityFeatures.invertColors;
  }

  void _resolveImage() {
    final ScrollAwareImageProvider provider = ScrollAwareImageProvider<Object>(
      context: _scrollAwareContext,
      imageProvider: widget.image,
    );
    final ImageStream newStream = provider.resolve(
      createLocalImageConfiguration(
        context,
        size: widget.width != null && widget.height != null
            ? Size(widget.width!, widget.height!)
            : null,
      ),
    );
    _updateSourceStream(newStream);
  }

  ImageStreamListener? _imageStreamListener;

  ImageStreamListener _getListener({bool recreateListener = false}) {
    if (_imageStreamListener == null || recreateListener) {
      _lastException = null;
      _imageStreamListener = ImageStreamListener(
        _handleImageFrame,
        onChunk: _handleImageChunk,
        onError: (Object error, StackTrace? stackTrace) {
          final wasLoading =
              autoReadingImageState == AutoReadingImageState.loading;
          _cancelProgressUpdate();
          setState(() {
            _lastException = error;
          });
          if (wasLoading) widget.onLoadSettled?.call();
        },
      );
    }
    return _imageStreamListener!;
  }

  void _handleImageFrame(ImageInfo imageInfo, bool synchronousCall) {
    final wasLoading = autoReadingImageState == AutoReadingImageState.loading;
    _cancelProgressUpdate();
    setState(() {
      _replaceImage(info: imageInfo);
      _maybeBakeShader();
      _loadingProgress = null;
      _lastException = null;
      _frameNumber = _frameNumber == null ? 0 : _frameNumber! + 1;
      _wasSynchronouslyLoaded = _wasSynchronouslyLoaded | synchronousCall;
    });
    if (wasLoading) widget.onLoadSettled?.call();
    widget.onSizeKnown?.call();
    _requestCrop();
  }

  void _handleImageChunk(ImageChunkEvent event) {
    _pendingProgress = event;
    _progressFrame ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _progressFrame = null;
      final progress = _pendingProgress;
      _pendingProgress = null;
      if (!mounted || progress == null) return;
      setState(() {
        _loadingProgress = progress;
        _lastException = null;
      });
    });
  }

  void _cancelProgressUpdate() {
    if (_progressFrame case final frame?) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    }
    _progressFrame = null;
    _pendingProgress = null;
  }

  Rect _sourceRect(Size imageSize) {
    final crop = _cropRect;
    if (crop == null) return Offset.zero & imageSize;
    if (widget.splitWideImage && shouldSplitWideImage(imageSize)) {
      final margin = math.min(crop.left, imageSize.width - crop.right);
      return Rect.fromLTRB(
        margin,
        0,
        imageSize.width - margin,
        imageSize.height,
      );
    }
    return crop;
  }

  void _requestCrop() {
    final crop = widget.whiteBorderCrop;
    final image = _imageInfo?.image;
    final completer = _imageStream?.completer;
    final decoded = completer is ImageDecodeInfo
        ? completer as ImageDecodeInfo
        : null;
    final decodeIdentity = decoded?.decodeIdentity;
    if (!mounted ||
        crop == null ||
        image == null ||
        _bakedImage != null ||
        _cropPending ||
        _cropRect != null ||
        decoded?.frameCount != 1 ||
        decodeIdentity == null) {
      return;
    }
    final generation = ++_cropGeneration;
    final retryRevision = crop.retryRevision;
    _cropPending = true;
    final result = crop.detect(image, (
      widget.cropIdentity ?? widget.image,
      decodeIdentity,
    ));
    Future<ui.Rect?>.value(result).then((rect) {
      if (!mounted ||
          generation != _cropGeneration ||
          widget.whiteBorderCrop != crop ||
          _imageInfo?.image != image) {
        return;
      }
      setState(() {
        _cropPending = false;
        _cropRect = rect;
      });
      if (rect == null && retryRevision != crop.retryRevision) {
        _requestCrop();
      }
    });
  }

  /// Starts a GPU bake of the new page when the Anime4K shader switch is
  /// on. Only the first frame is baked; animated images and bake failures
  /// keep the original draw path.
  void _maybeBakeShader() {
    final info = _imageInfo;
    if (info == null || _frameNumber != 0 || !Anime4KShader.isEnabled) {
      _discardBaked();
      return;
    }
    final token = ++_bakeToken;
    Anime4KShader.bake(info.image).then((baked) {
      if (!mounted || token != _bakeToken) {
        baked?.dispose();
        return;
      }
      if (baked == null) return;
      setState(() {
        _bakedImage?.dispose();
        _bakedImage = baked;
        _cropGeneration++;
        _cropPending = false;
        _cropRect = null;
      });
    });
  }

  void _discardBaked() {
    _bakeToken++;
    final old = _bakedImage;
    _bakedImage = null;
    if (old != null) {
      SchedulerBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _requestCrop();
  }

  void _replaceImage({required ImageInfo? info}) {
    _discardBaked();
    _cropGeneration++;
    _cropPending = false;
    _cropRect = null;
    final ImageInfo? oldImageInfo = _imageInfo;
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => oldImageInfo?.dispose(),
    );
    _imageInfo = info;
  }

  // Updates _imageStream to newStream, and moves the stream listener
  // registration from the old stream to the new stream (if a listener was
  // registered).
  void _updateSourceStream(ImageStream newStream) {
    if (_imageStream?.key == newStream.key) {
      return;
    }
    _cancelProgressUpdate();

    if (_isListeningToStream) {
      _imageStream!.removeListener(_getListener());
    }

    if (!widget.gaplessPlayback) {
      setState(() {
        _replaceImage(info: null);
      });
    }

    setState(() {
      _loadingProgress = null;
      _lastException = null;
      _frameNumber = null;
      _wasSynchronouslyLoaded = false;
    });

    _imageStream = newStream;
    if (_isListeningToStream) {
      _imageStream!.addListener(_getListener());
    }
  }

  void _listenToStream() {
    if (_isListeningToStream) {
      return;
    }

    _imageStream!.addListener(_getListener());
    _completerHandle?.dispose();
    _completerHandle = null;

    _isListeningToStream = true;
  }

  /// Stops listening to the image stream, if this state object has attached a
  /// listener.
  ///
  /// If the listener from this state is the last listener on the stream, the
  /// stream will be disposed. To keep the stream alive, set `keepStreamAlive`
  /// to true, which create [ImageStreamCompleterHandle] to keep the completer
  /// alive and is compatible with the [TickerMode] being off.
  void _stopListeningToStream({bool keepStreamAlive = false}) {
    _cancelProgressUpdate();
    if (!_isListeningToStream) {
      return;
    }

    if (keepStreamAlive &&
        _completerHandle == null &&
        _imageStream?.completer != null) {
      _completerHandle = _imageStream!.completer!.keepAlive();
    }

    _imageStream!.removeListener(_getListener());
    _isListeningToStream = false;
  }

  @override
  Widget build(BuildContext context) {
    if (_lastException != null) {
      // display error and retry button on screen
      return SizedBox(
        height: widget.height == null ? 300 : null,
        width: widget.width == null ? 300 : null,
        child: Center(
          child: SizedBox(
            height: 300,
            child: Column(
              children: [
                Expanded(
                  child: Center(
                    child: Text(_lastException.toString(), maxLines: 3),
                  ),
                ),
                const SizedBox(height: 4),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: Listener(
                    onPointerDown: (details) {
                      ReaderTapScope.maybeOf(context)?.ignoreNextTap();
                      _cancelProgressUpdate();
                      setState(() {
                        _loadingProgress = null;
                        _lastException = null;
                      });
                      _resolveImage();
                    },
                    child: SizedBox(
                      width: 84,
                      height: 36,
                      child: Center(
                        child: Text(
                          "Retry".tl,
                          style: TextStyle(color: Colors.blue),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constrains) {
        var width = widget.width;
        var height = widget.height;

        if (_imageInfo != null) {
          // Record the height and the width of the image
          _cache[widget.image.hashCode] = Size(
            _imageInfo!.image.width.toDouble(),
            _imageInfo!.image.height.toDouble(),
          );
        }

        Size? cacheSize = _cache[widget.image.hashCode];
        if (cacheSize != null) {
          final sourceSize = _sourceRect(cacheSize).size;
          final displaySize =
              widget.splitWideImage && shouldSplitWideImage(cacheSize)
              ? Size(sourceSize.width / 2, sourceSize.height * 2)
              : sourceSize;
          if (width == double.infinity) {
            width = constrains.maxWidth;
            height = width * displaySize.height / displaySize.width;
          } else if (height == double.infinity) {
            height = constrains.maxHeight;
            width = height * displaySize.width / displaySize.height;
          }
        } else {
          if (width == double.infinity) {
            width = constrains.maxWidth;
            height = 300;
          } else if (height == double.infinity) {
            height = constrains.maxHeight;
            width = 300;
          }
        }

        if (_imageInfo != null) {
          final imageSize = Size(
            _imageInfo!.image.width.toDouble(),
            _imageInfo!.image.height.toDouble(),
          );
          final shouldSplit =
              widget.splitWideImage && shouldSplitWideImage(imageSize);
          // build image
          final sourceRect = _bakedImage == null
              ? _sourceRect(imageSize)
              : Offset.zero & imageSize;
          Widget result = shouldSplit || sourceRect != Offset.zero & imageSize
              ? _SplitWideImage(
                  image: _bakedImage ?? _imageInfo!.image,
                  sourceRect: sourceRect,
                  split: shouldSplit,
                  scale: _imageInfo!.scale,
                  width: width,
                  height: height,
                  color: widget.color,
                  opacity: widget.opacity,
                  colorBlendMode: widget.colorBlendMode,
                  fit: widget.fit,
                  alignment: widget.alignment,
                  matchTextDirection: widget.matchTextDirection,
                  invertColors: _invertColors,
                  isAntiAlias: widget.isAntiAlias,
                  filterQuality: widget.filterQuality,
                  splitInvert: widget.splitWideImageInvert,
                )
              : RawImage(
                  // Do not clone the image, because RawImage is a stateless wrapper.
                  // The image will be disposed by this state object when it is not needed
                  // anymore, such as when it is unmounted or when the image stream pushes
                  // a new image.
                  image: _bakedImage ?? _imageInfo?.image,
                  debugImageLabel: _imageInfo?.debugLabel,
                  width: width,
                  height: height,
                  scale: _imageInfo?.scale ?? 1.0,
                  color: widget.color,
                  opacity: widget.opacity,
                  colorBlendMode: widget.colorBlendMode,
                  fit: widget.fit,
                  alignment: widget.alignment,
                  repeat: widget.repeat,
                  centerSlice: widget.centerSlice,
                  matchTextDirection: widget.matchTextDirection,
                  invertColors: _invertColors,
                  isAntiAlias: widget.isAntiAlias,
                  filterQuality: widget.filterQuality,
                );

          if (!widget.excludeFromSemantics) {
            result = Semantics(
              container: widget.semanticLabel != null,
              image: true,
              label: widget.semanticLabel ?? '',
              child: result,
            );
          }
          result = SizedBox(
            width: width,
            height: height,
            child: Center(child: result),
          );
          return widget.showImageDimensions
              ? ImageDimensionsOverlay(
                  size: decodedOriginalSize(_imageStream, _imageInfo!),
                  child: result,
                )
              : result;
        } else {
          // build progress
          return SizedBox(
            width: width,
            height: height,
            child: Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 3,
                  backgroundColor: context.colorScheme.surfaceContainer,
                  value:
                      (_loadingProgress != null &&
                          _loadingProgress!.expectedTotalBytes != null &&
                          _loadingProgress!.expectedTotalBytes! != 0)
                      ? _loadingProgress!.cumulativeBytesLoaded /
                            _loadingProgress!.expectedTotalBytes!
                      : 0,
                ),
              ),
            ),
          );
        }
      },
    );
  }

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty<ImageStream>('stream', _imageStream));
    properties.add(DiagnosticsProperty<ImageInfo>('pixels', _imageInfo));
    properties.add(
      DiagnosticsProperty<ImageChunkEvent>('loadingProgress', _loadingProgress),
    );
    properties.add(DiagnosticsProperty<int>('frameNumber', _frameNumber));
    properties.add(
      DiagnosticsProperty<bool>(
        'wasSynchronouslyLoaded',
        _wasSynchronouslyLoaded,
      ),
    );
  }
}

class _SplitWideImage extends StatelessWidget {
  const _SplitWideImage({
    required this.image,
    required this.sourceRect,
    required this.split,
    required this.scale,
    required this.width,
    required this.height,
    required this.color,
    required this.opacity,
    required this.colorBlendMode,
    required this.fit,
    required this.alignment,
    required this.matchTextDirection,
    required this.invertColors,
    required this.isAntiAlias,
    required this.filterQuality,
    required this.splitInvert,
  });

  final ui.Image image;

  final Rect sourceRect;

  final bool split;

  final double scale;

  final double? width;

  final double? height;

  final Color? color;

  final Animation<double>? opacity;

  final BlendMode? colorBlendMode;

  final BoxFit? fit;

  final AlignmentGeometry alignment;

  final bool matchTextDirection;

  final bool invertColors;

  final bool isAntiAlias;

  final FilterQuality filterQuality;

  final bool splitInvert;

  @override
  Widget build(BuildContext context) {
    Widget result = CustomPaint(
      size: Size(
        width ?? sourceRect.width / scale / (split ? 2 : 1),
        height ?? sourceRect.height / scale * (split ? 2 : 1),
      ),
      painter: _SplitWideImagePainter(
        image: image,
        sourceRect: sourceRect,
        split: split,
        scale: scale,
        color: color,
        colorBlendMode: colorBlendMode,
        fit: fit,
        alignment: alignment.resolve(Directionality.maybeOf(context)),
        matchTextDirection: matchTextDirection,
        textDirection: Directionality.maybeOf(context),
        invertColors: invertColors,
        isAntiAlias: isAntiAlias,
        filterQuality: filterQuality,
        splitInvert: splitInvert,
      ),
    );
    if (opacity != null) {
      result = FadeTransition(opacity: opacity!, child: result);
    }
    return SizedBox(width: width, height: height, child: result);
  }
}

class _SplitWideImagePainter extends CustomPainter {
  const _SplitWideImagePainter({
    required this.image,
    required this.sourceRect,
    required this.split,
    required this.scale,
    required this.color,
    required this.colorBlendMode,
    required this.fit,
    required this.alignment,
    required this.matchTextDirection,
    required this.textDirection,
    required this.invertColors,
    required this.isAntiAlias,
    required this.filterQuality,
    required this.splitInvert,
  });

  final ui.Image image;

  final Rect sourceRect;

  final bool split;

  final double scale;

  final Color? color;

  final BlendMode? colorBlendMode;

  final BoxFit? fit;

  final Alignment alignment;

  final bool matchTextDirection;

  final TextDirection? textDirection;

  final bool invertColors;

  final bool isAntiAlias;

  final FilterQuality filterQuality;

  final bool splitInvert;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final imageSize = sourceRect.size;
    final displaySize =
        (split ? Size(imageSize.width / 2, imageSize.height * 2) : imageSize) /
        scale;
    final fitted = applyBoxFit(fit ?? BoxFit.scaleDown, displaySize, size);
    final destination = alignment.inscribe(
      fitted.destination,
      Offset.zero & size,
    );
    final slices = splitWideImageSlices(
      invert:
          splitInvert ^
          (matchTextDirection && textDirection == TextDirection.rtl),
    );
    final paint = Paint()
      ..isAntiAlias = isAntiAlias
      ..filterQuality = filterQuality
      ..invertColors = invertColors;
    if (color != null) {
      paint.colorFilter = ColorFilter.mode(
        color!,
        colorBlendMode ?? BlendMode.srcIn,
      );
    }

    if (!split) {
      final source = alignment.inscribe(fitted.source * scale, sourceRect);
      final flip = matchTextDirection && textDirection == TextDirection.rtl;
      canvas.save();
      if (flip) {
        canvas.translate(size.width, 0);
        canvas.scale(-1, 1);
      }
      canvas.drawImageRect(image, source, destination, paint);
      canvas.restore();
      return;
    }
    for (final slice in slices) {
      final source = Rect.fromLTWH(
        sourceRect.left + imageSize.width * slice.sourceLeft,
        sourceRect.top,
        imageSize.width * slice.sourceWidth,
        imageSize.height,
      );
      final target = Rect.fromLTWH(
        destination.left,
        destination.top + destination.height * slice.displayTop,
        destination.width,
        destination.height * slice.displayHeight,
      );
      canvas.drawImageRect(image, source, target, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SplitWideImagePainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.sourceRect != sourceRect ||
        oldDelegate.split != split ||
        oldDelegate.scale != scale ||
        oldDelegate.color != color ||
        oldDelegate.colorBlendMode != colorBlendMode ||
        oldDelegate.fit != fit ||
        oldDelegate.alignment != alignment ||
        oldDelegate.matchTextDirection != matchTextDirection ||
        oldDelegate.textDirection != textDirection ||
        oldDelegate.invertColors != invertColors ||
        oldDelegate.isAntiAlias != isAntiAlias ||
        oldDelegate.filterQuality != filterQuality ||
        oldDelegate.splitInvert != splitInvert;
  }
}
