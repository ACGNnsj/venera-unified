part of 'gallery_view.dart';

extension _GalleryViewBuild on GalleryModeState {
  // Preserve the legacy gallery contract: image processing retains the current
  // display page, including for prefetch, while translation lookup uses the
  // source image ordinal (imageNumber ?? page).
  ReaderImageProvider _imageProvider(String key, {int? imageNumber}) {
    final translation = ReaderImageProvider.translationFor(
      sourceKey: data.sourceKey,
      cid: data.comicId,
      eid: data.chapterId,
      page: imageNumber ?? page,
    );
    return ReaderImageProvider(
      key,
      data.sourceKey,
      data.comicId,
      data.chapterId,
      page,
      enableResize: true,
      retryLoadErrors: false,
      automaticImageRetry: widget.imageWork.automaticImageRetry,
      decodePixelBudget: data.decodePixelBudget,
      diagnostics: widget.imageWork.diagnostics,
      translationKey: translation.key,
      translationConfig: translation.config,
      translated: translation.translated,
      upscaleEnabled: ReaderImageProvider.currentUpscaleEnabled,
    );
  }

  ReaderDisplayImageProvider _displayImage(String key, {int? imageNumber}) =>
      ReaderDisplayImageProvider(
        _imageProvider(key, imageNumber: imageNumber),
        widget.imageWork,
      );

  Widget _buildPhotoPage(BuildContext context, int index) {
    final decoration = BoxDecoration(color: context.colorScheme.surface);
    if (index == 0 || index == totalPages + 1) {
      return ClipRect(
        child: PhotoView.customChild(
          backgroundDecoration: decoration,
          child: const SizedBox(),
        ),
      );
    }
    if (isChapterCommentsPage(index)) {
      return ClipRect(
        child: PhotoView.customChild(
          backgroundDecoration: decoration,
          child: widget.commentsBuilder?.call(context) ?? const SizedBox(),
        ),
      );
    }
    final originalContent = data.content;
    final originalWork = widget.imageWork;
    final (start, end) = getPageImagesRange(index);
    final images = List.generate(end - start, (i) => start + i);
    _measureImages(start, end);
    return _GalleryPhotoPage(
      key: ValueKey((
        data.content,
        widget.imageWork,
        data.sourceKey,
        data.comicId,
        data.chapterId,
        data.layout.imagesPerPage,
        data.layout.singleImageOnFirstPage,
        data.vertical,
        data.reverse,
        index,
      )),
      activePage: _activePage,
      index: index,
      onController: (controller, attached) {
        if (attached) {
          photoViewControllers[index] = controller;
        } else if (identical(photoViewControllers[index], controller)) {
          photoViewControllers.remove(index);
        }
      },
      builder: (context, photoPage) {
        final controller = photoPage.controller;
        final subtitleDisplay = SubtitleScope.of(context);
        if (subtitleDisplay != null) {
          unawaited(subtitleDisplay.ensure(data.chapterId));
        }
        final hasSubtitles =
            subtitleDisplay?.hasDialogues(
              data.chapterId,
              data.images[images.first],
            ) ==
            true;
        if (!hasSubtitles &&
            (data.layout.imagesPerPage == 1 || images.length == 1)) {
          final image = _displayImage(
            data.images[images[0]],
            imageNumber: images[0] + 1,
          );
          final photo = PhotoView(
            backgroundDecoration: decoration,
            filterQuality: FilterQuality.medium,
            controller: controller,
            imageProvider: image,
            fit: BoxFit.contain,
            loadingBuilder: (context, event) => _buildLoading(
              context,
              event,
              message: photoPage.retryProgressMessage,
            ),
            errorBuilder: (_, error, stack, retry) {
              photoPage.imageFailed(error);
              if (identical(originalContent, data.content) &&
                  identical(originalWork, widget.imageWork)) {
                _singleImageStates[index] = photoPage.retryPending
                    ? AutoReadingImageState.loading
                    : AutoReadingImageState.failed;
              }
              return Center(
                child: SingleChildScrollView(
                  child: Listener(
                    onPointerDown: (_) =>
                        ReaderTapScope.maybeOf(context)?.ignoreNextTap(),
                    child: NetworkError(
                      withAppbar: false,
                      message: photoPage.retryMessage(error),
                      retry: photoPage.retryQueued
                          ? null
                          : photoPage.requestImageRetry,
                    ),
                  ),
                ),
              );
            },
          );
          // On explicit retry rebind only the failed photo and its size probe.
          // Both share one display stream, including the first frame/error.
          return data.showImageDimensions ||
                  data.observeImageReadiness ||
                  photoPage.attempt > 0
              ? ReaderImageDimensions(
                  key: ValueKey(photoPage.attempt),
                  image: image,
                  showDimensions: data.showImageDimensions,
                  onLoadState: (state) {
                    if (state == AutoReadingImageState.ready) {
                      photoPage.imageResolved();
                    }
                    if (mounted &&
                        !_disposed &&
                        identical(originalContent, data.content) &&
                        identical(originalWork, widget.imageWork)) {
                      _singleImageStates[index] =
                          state == AutoReadingImageState.failed &&
                              (photoPage.awaitingRetry || photoPage.retryQueued)
                          ? AutoReadingImageState.loading
                          : state;
                    }
                  },
                  child: photo,
                )
              : photo;
        }
        return PhotoView.customChild(
          backgroundDecoration: decoration,
          childSize: MediaQuery.sizeOf(context),
          controller: controller,
          minScale: PhotoViewComputedScale.contained * 1.0,
          maxScale: PhotoViewComputedScale.covered * 10.0,
          child: buildPageImages(images),
        );
      },
    );
  }

  Widget _buildLoading(
    BuildContext context,
    ImageChunkEvent? event, {
    String? message,
  }) {
    final indicator = SizedBox(
      width: 20.0,
      height: 20.0,
      child: CircularProgressIndicator(
        backgroundColor: context.colorScheme.surfaceContainerHigh,
        value: event == null || event.expectedTotalBytes == null
            ? (AnimationPolicy.disabledOf(context) ? .5 : null)
            : event.cumulativeBytesLoaded / event.expectedTotalBytes!,
      ),
    );
    return PhotoView.customChild(
      childSize: MediaQuery.of(context).size,
      initialScale: PhotoViewComputedScale.contained,
      minScale: PhotoViewComputedScale.contained * 1.0,
      maxScale: PhotoViewComputedScale.covered * 10.0,
      backgroundDecoration: BoxDecoration(color: context.colorScheme.surface),
      child: Center(
        child: message == null
            ? indicator
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  indicator,
                  const SizedBox(height: 12),
                  Text(message, maxLines: 1, overflow: TextOverflow.ellipsis),
                ],
              ),
      ),
    );
  }

  Widget buildPageImages(List<int> images) {
    final axis = data.vertical ? Axis.vertical : Axis.horizontal;
    if (images.isEmpty) return const SizedBox.shrink();
    // Right-to-left reading reverses the layout order, but each image keeps
    // its own number so translations and processing still address it.
    final order = galleryPageOrder(
      [for (final index in images) data.images[index]],
      images.first,
      rightToLeft: data.reverse,
    );

    final List<Widget> imageWidgets;

    if (order.length == 2) {
      Widget half((String, int) entry, Alignment alignment) {
        final (imageKey, number) = entry;
        return Expanded(
          child: ComicImage(
            subtitleImage: (chapter: data.chapterId, imageKey: imageKey),
            width: double.infinity,
            height: double.infinity,
            image: _displayImage(imageKey, imageNumber: number),
            showImageDimensions: data.showImageDimensions,
            fit: BoxFit.contain,
            alignment: alignment,
            onInit: (state) => imageStates[state] = number - 1,
            onDispose: (state) => imageStates.remove(state),
          ),
        );
      }

      imageWidgets = [
        half(
          order[0],
          axis == Axis.vertical
              ? Alignment.bottomCenter
              : Alignment.centerRight,
        ),
        half(
          order[1],
          axis == Axis.vertical ? Alignment.topCenter : Alignment.centerLeft,
        ),
      ];
    } else {
      imageWidgets = [
        for (final (imageKey, number) in order)
          Expanded(
            child: ComicImage(
              subtitleImage: (chapter: data.chapterId, imageKey: imageKey),
              image: _displayImage(imageKey, imageNumber: number),
              showImageDimensions: data.showImageDimensions,
              fit: BoxFit.contain,
              onInit: (state) => imageStates[state] = number - 1,
              onDispose: (state) => imageStates.remove(state),
            ),
          ),
      ];
    }

    return axis == Axis.vertical
        ? Column(children: imageWidgets)
        : Row(children: imageWidgets);
  }
}

/// Keep a loaded neighbour's image mounted when it becomes active. Its zoom
/// resets in place, and its controller is released only on actual unmount.
class _GalleryPhotoPage extends StatefulWidget {
  const _GalleryPhotoPage({
    super.key,
    required this.activePage,
    required this.index,
    required this.onController,
    required this.builder,
  });
  final ValueNotifier<int> activePage;
  final int index;
  final void Function(PhotoViewController, bool) onController;
  final Widget Function(BuildContext, _GalleryPhotoPageState) builder;
  @override
  State<_GalleryPhotoPage> createState() => _GalleryPhotoPageState();
}

class _GalleryPhotoPageState extends State<_GalleryPhotoPage>
    with ReaderImageRetry<_GalleryPhotoPage> {
  final controller = PhotoViewController();
  int attempt = 0;

  @override
  void retryImage() => setState(() => attempt++);

  @override
  void initState() {
    super.initState();
    widget.onController(controller, true);
    widget.activePage.addListener(_onActivePageChanged);
  }

  void _onActivePageChanged() {
    if (widget.activePage.value == widget.index) controller.reset();
  }

  @override
  void didUpdateWidget(covariant _GalleryPhotoPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activePage != widget.activePage) {
      oldWidget.activePage.removeListener(_onActivePageChanged);
      widget.activePage.addListener(_onActivePageChanged);
    }
  }

  @override
  Widget build(BuildContext context) =>
      ClipRect(child: widget.builder(context, this));
  @override
  void dispose() {
    widget.activePage.removeListener(_onActivePageChanged);
    widget.onController(controller, false);
    controller.dispose();
    super.dispose();
  }
}
