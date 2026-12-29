part of 'comic_image.dart';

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

    final center = image.width / 2;
    final sourceSize = split
        ? stackedImageSize(sourceRect, center)
        : sourceRect.size;
    final displaySize = sourceSize / scale;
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
      final region = slice.paintedRegion(
        crop: sourceRect,
        center: center,
        destination: destination,
      );
      canvas.drawImageRect(image, region.source, region.target, paint);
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

class _ComicImageErrorView extends StatelessWidget {
  const _ComicImageErrorView({
    required this.width,
    required this.height,
    required this.message,
    required this.onRetry,
  });

  final double? width;
  final double? height;
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height == null ? 300 : null,
      width: width == null ? 300 : null,
      child: Center(
        child: SizedBox(
          height: 300,
          child: Column(
            children: [
              Expanded(child: Center(child: Text(message, maxLines: 3))),
              const SizedBox(height: 4),
              Listener(
                onPointerDown: (_) =>
                    ReaderTapScope.maybeOf(context)?.ignoreNextTap(),
                child: FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(96, 48),
                  ),
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: Text('Retry'.tl),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

extension _ComicImageSubtitleLayer on ComicImageState {
  Widget _wrapComicImageSubtitles(
    BuildContext context,
    Widget child, {
    required Size imageSize,
    required Rect sourceRect,
    required bool shouldSplit,
  }) {
    final subtitle = widget.subtitleImage;
    if (subtitle == null || SubtitleScope.of(context) == null) {
      return child;
    }
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: PageSubtitleLayer(
            chapter: subtitle.chapter,
            imageKey: subtitle.imageKey,
            original: decodedOriginalSize(_imageStream, _imageInfo!),
            decoded: imageSize,
            crop: sourceRect,
            fit: widget.fit ?? BoxFit.scaleDown,
            alignment: widget.alignment.resolve(
              Directionality.maybeOf(context),
            ),
            split: shouldSplit,
            invert:
                widget.splitWideImageInvert ^
                (widget.matchTextDirection &&
                    Directionality.maybeOf(context) == TextDirection.rtl),
            scale: _imageInfo!.scale,
          ),
        ),
      ],
    );
  }

  Widget _buildLoadingProgress(
    BuildContext context,
    double? width,
    double? height,
  ) {
    final progress = SizedBox(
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
    );
    final message = retryProgressMessage;
    return SizedBox(
      width: width,
      height: height,
      child: Center(
        child: message == null
            ? progress
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  progress,
                  const SizedBox(height: 8),
                  Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
      ),
    );
  }
}
