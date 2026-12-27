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
