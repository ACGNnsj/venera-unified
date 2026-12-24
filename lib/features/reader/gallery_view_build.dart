part of 'gallery_view.dart';

extension _GalleryViewBuild on GalleryModeState {
  // Preserve the legacy gallery contract: image processing receives the current
  // display page, including for prefetch, rather than the source image index.
  ReaderImageProvider _imageProvider(String key) {
    final translation = ReaderImageProvider.translationFor(
      sourceKey: data.sourceKey,
      cid: data.comicId,
      eid: data.chapterId,
      page: page,
    );
    return ReaderImageProvider(
      key,
      data.sourceKey,
      data.comicId,
      data.chapterId,
      page,
      enableResize: true,
      decodePixelBudget: data.decodePixelBudget,
      diagnostics: widget.imageWork.diagnostics,
      translationKey: translation.key,
      translationConfig: translation.config,
      translated: translation.translated,
    );
  }

  ReaderDisplayImageProvider _displayImage(String key) =>
      ReaderDisplayImageProvider(_imageProvider(key), widget.imageWork);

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
      builder: (context, controller) {
        if (data.layout.imagesPerPage == 1 || images.length == 1) {
          final image = _displayImage(data.images[images[0]]);
          Widget photo([VoidCallback? reload]) => PhotoView(
            backgroundDecoration: decoration,
            filterQuality: FilterQuality.medium,
            controller: controller,
            imageProvider: image,
            fit: BoxFit.contain,
            loadingBuilder: _buildLoading,
            errorBuilder: (_, error, stack, retry) => NetworkError(
              message: error.toString(),
              retry: () {
                _lastPrecache = null;
                _imagePrecache.replace(const [], ImageConfiguration.empty);
                _schedulePrecache(index);
                retry();
                reload?.call();
              },
            ),
          );
          return data.showImageDimensions || data.observeImageReadiness
              ? ReaderImageDimensions(
                  image: image,
                  showDimensions: data.showImageDimensions,
                  onLoadState: (state) {
                    if (mounted &&
                        !_disposed &&
                        identical(originalContent, data.content) &&
                        identical(originalWork, widget.imageWork)) {
                      _singleImageStates[index] = state;
                    }
                  },
                  builder: photo,
                )
              : photo();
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

  Widget _buildLoading(BuildContext context, ImageChunkEvent? event) {
    return PhotoView.customChild(
      childSize: MediaQuery.of(context).size,
      initialScale: PhotoViewComputedScale.contained,
      minScale: PhotoViewComputedScale.contained * 1.0,
      maxScale: PhotoViewComputedScale.covered * 10.0,
      backgroundDecoration: BoxDecoration(color: context.colorScheme.surface),
      child: Center(
        child: SizedBox(
          width: 20.0,
          height: 20.0,
          child: CircularProgressIndicator(
            backgroundColor: context.colorScheme.surfaceContainerHigh,
            value: event == null || event.expectedTotalBytes == null
                ? null
                : event.cumulativeBytesLoaded / event.expectedTotalBytes!,
          ),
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
            width: double.infinity,
            height: double.infinity,
            image: _displayImage(imageKey),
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
              image: _displayImage(imageKey),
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
