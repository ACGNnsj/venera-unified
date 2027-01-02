part of 'continuous_view.dart';

extension _ContinuousBuild on ContinuousModeState {
  Widget _buildFlowEnd(BuildContext context) {
    if (!crossChapter) return const SizedBox();
    if (_waterfall.loadingAfter) {
      return SizedBox(
        height: 96,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: AnimationPolicy.disabledOf(context) ? .5 : null,
                ),
              ),
              const SizedBox(width: 12),
              Text('Loading next chapter'.tl),
            ],
          ),
        ),
      );
    }
    if (_waterfall.afterError != null) {
      return ClickInkWell(
        onTap: () {
          _waterfall.retryAfter();
          _ensureWaterfallImagesAfter(_flowImageCount);
        },
        child: SizedBox(
          height: 120,
          child: Center(
            child: Text(
              '${'Failed to load next chapter'.tl}\n${'Tap to retry'.tl}',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    var lastChapter = !_waterfallFlow.isEmpty
        ? _waterfallFlow.lastChapter!
        : currentChapter;
    if (lastChapter >= data.maxChapter) {
      return SizedBox(
        height: 96,
        child: Center(child: Text('No more chapters'.tl)),
      );
    }
    return const SizedBox(height: 48);
  }

  String _chapterTitle(int chapter) {
    return widget.chapterTitle(chapter);
  }

  Widget _buildChapterDivider(
    BuildContext context,
    WaterfallImageRef imageRef,
  ) {
    if (!crossChapter || !imageRef.isFirstInSegment) {
      return const SizedBox();
    }
    if (!data.showChapterDividers) return const SizedBox(height: 8);
    // The first loaded segment is not stable: prefetch can prepend an earlier
    // chapter. Always reserve its title before any image finishes decoding.
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: context.colorScheme.surfaceContainerHighest.toOpacity(0.72),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: context.colorScheme.outlineVariant.toOpacity(0.7),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            child: Text(
              'Continue to @chapter'.tlParams({
                'chapter': _chapterTitle(imageRef.position.chapter),
              }),
              style: TextStyle(
                color: context.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFlowItem(BuildContext context, int index) {
    if (index == 0) {
      return const SizedBox();
    }
    if (index == _flowImageCount + 1) {
      return _buildFlowEnd(context);
    }
    var imageRef = _imageRefAt(index);
    if (imageRef == null) {
      return const SizedBox();
    }
    double? width, height;
    if (!data.vertical) {
      height = double.infinity;
    } else {
      width = double.infinity;
    }

    final translation = ReaderImageProvider.translationFor(
      sourceKey: data.sourceKey,
      cid: data.comicId,
      eid: imageRef.position.chapterId,
      page: imageRef.position.imageNumber,
    );
    final image = ReaderImageProvider(
      imageRef.imageKey,
      data.sourceKey,
      data.comicId,
      imageRef.position.chapterId,
      imageRef.position.imageNumber,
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

    var comicImage = SizeChangedLayoutNotifier(
      child: ComicImage(
        subtitleImage: (
          chapter: imageRef.position.chapterId,
          imageKey: imageRef.imageKey,
        ),
        filterQuality: FilterQuality.medium,
        image: ReaderDisplayImageProvider(image, widget.imageWork),
        width: width,
        height: height,
        fit: BoxFit.contain,
        splitWideImage: _splitWideImages,
        splitWideImageInvert: _splitWideImagesInvert,
        showImageDimensions: data.showImageDimensions,
        whiteBorderCrop: data.vertical && data.cropWhiteBorders
            ? _whiteBorderCrop
            : null,
        cropIdentity: image.key,
        cropPageNumber: imageRef.position.imageNumber,
        onInit: (state) => imageStates.add(state),
        onDispose: (state) => imageStates.remove(state),
        onSizeKnown: _schedulePositionUpdate,
        // A cached or failed image can keep the placeholder's exact size.
        onLoadSettled: _reserveResumeSpace ? _schedulePositionUpdate : null,
      ),
    );

    return ColoredBox(
      color: context.colorScheme.surface,
      child: data.vertical
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: [_buildChapterDivider(context, imageRef), comicImage],
            )
          : comicImage,
    );
  }

  Widget _buildFlowList(BuildContext context, BoxConstraints viewport) {
    // Keep the saved page's leading edge reachable while the short placeholders
    // at the end of a chapter are being replaced by images of known size.
    final padding = !_reserveResumeSpace
        ? null
        : switch ((data.vertical, data.reverse)) {
            (true, false) => EdgeInsets.only(bottom: viewport.maxHeight),
            (true, true) => EdgeInsets.only(top: viewport.maxHeight),
            (false, false) => EdgeInsets.only(right: viewport.maxWidth),
            (false, true) => EdgeInsets.only(left: viewport.maxWidth),
          };
    return ScrollablePositionedList.builder(
      padding: padding,
      initialScrollIndex: currentPage,
      itemScrollController: itemScrollController,
      itemPositionsListener: itemPositionsListener,
      itemCount: _flowItemCount,
      addSemanticIndexes: false,
      scrollDirection: data.vertical ? Axis.vertical : Axis.horizontal,
      reverse: data.reverse,
      physics: ContinuousLayoutPhysics(
        controller: _scrollController!,
        parent:
            isCTRLPressed ||
                ContinuousModeState._isMouseScrolling ||
                disableScroll
            ? const NeverScrollableScrollPhysics()
            : isZoomedIn
            ? const ClampingScrollPhysics()
            : const BouncingScrollPhysics(),
      ),
      itemBuilder: (context, index) {
        return ContinuousScrollAnchor(
          controller: _scrollController!,
          index: index,
          child: _buildFlowItem(context, index),
        );
      },
    );
  }

  Widget _build(BuildContext context) {
    Widget widget = ScrollConfiguration(
      behavior: const MaterialScrollBehavior().copyWith(
        scrollbars: false,
        dragDevices: _kTouchLikeDeviceTypes,
      ),
      child: LayoutBuilder(builder: _buildFlowList),
    );

    widget = NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (_) {
        _schedulePositionUpdate();
        return false;
      },
      child: widget,
    );

    widget = Stack(
      children: [
        Positioned.fill(child: buildBackground(context)),
        Positioned.fill(child: widget),
      ],
    );

    widget = Listener(
      onPointerDown: (event) {
        fingers++;
        if (fingers > 1 && !disableScroll) {
          _setState(() {
            disableScroll = true;
          });
        }
        _futurePosition = null;
        if (ContinuousModeState._isMouseScrolling) {
          _setState(() {
            ContinuousModeState._isMouseScrolling = false;
          });
        }
      },
      onPointerUp: (event) {
        fingers--;
        if (fingers <= 1 && disableScroll) {
          _setState(() {
            disableScroll = false;
          });
        }
        if (fingers == 0) {
          if (jumpToPrevChapter) {
            this.widget.onFloatingButton(0);
            navigation.toChapter(currentChapter - 1, toLastPage: true);
          } else if (jumpToNextChapter) {
            this.widget.onFloatingButton(0);
            navigation.toChapter(currentChapter + 1);
          }
        }
      },
      onPointerCancel: (event) {
        fingers--;
        if (fingers <= 1 && disableScroll) {
          _setState(() {
            disableScroll = false;
          });
        }
      },
      onPointerMove: (event) {
        Offset value = event.delta;
        if (photoViewController.scale == 1 || fingers != 1) {
          return;
        }
        Offset offset;
        var sp = scrollController.position;
        if (sp.pixels <= sp.minScrollExtent ||
            sp.pixels >= sp.maxScrollExtent) {
          offset = Offset(value.dx, value.dy);
        } else {
          if (data.vertical) {
            offset = Offset(value.dx, 0);
          } else {
            offset = Offset(0, value.dy);
          }
        }
        if (isLongPressing) {
          offset += value;
        }
        photoViewController.updateMultiple(
          position: photoViewController.position + offset,
        );
      },
      child: widget,
    );

    widget = NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification) {
          delayedSetIsScrolling(true);
        } else if (notification is ScrollEndNotification) {
          delayedSetIsScrolling(false);
        }

        var scale = photoViewController.scale ?? 1.0;

        if (notification is ScrollUpdateNotification &&
            (scale - 1).abs() < 0.05) {
          if (!scrollController.hasClients) return false;
          if (scrollController.position.pixels <=
                  scrollController.position.minScrollExtent &&
              !data.firstChapter &&
              !crossChapter) {
            if (!prepareToPrevChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              this.widget.onFloatingButton(-1);
              _setState(() {
                prepareToPrevChapter = true;
              });
            }
          } else if (scrollController.position.pixels >=
                  scrollController.position.maxScrollExtent &&
              !data.lastChapter &&
              !crossChapter) {
            if (!prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              this.widget.onFloatingButton(1);
              _setState(() {
                prepareToNextChapter = true;
              });
            }
          } else {
            this.widget.onFloatingButton(0);
            if (prepareToPrevChapter || prepareToNextChapter) {
              jumpToPrevChapter = false;
              jumpToNextChapter = false;
              _setState(() {
                prepareToPrevChapter = false;
                prepareToNextChapter = false;
              });
            }
          }
        }

        return true;
      },
      child: widget,
    );
    var width = this.widget.readerSize().width;
    var height = this.widget.readerSize().height;
    final pageMargin = resolveContinuousPageMargin(
      fraction: data.pageMargin,
      vertical: data.vertical,
    );
    // Prime disables the width cap while the page margin is active.
    if (data.pageMargin <= 0 &&
        data.limitImageWidth &&
        width / height > 0.7 &&
        data.vertical) {
      width = height * 0.7;
    }
    if (data.vertical) {
      final margin = data.sideMargin;
      final percent = margin;
      // Resize the flow itself so images retain their aspect ratio and scroll
      // extents match the visible content, including waterfall and auto-reading.
      width *= 1 - percent * 2 / 100;
    }
    // Page margins stay across the scrolling axis so pages still join.
    width *= pageMargin.widthScale;
    height *= pageMargin.heightScale;

    // Keep wheel and trackpad scrolling active across the full viewport,
    // including the blank margins around the narrowed image flow.
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerSignal: onPointerSignal,
      onPointerPanZoomUpdate: (event) {
        final zoomedIn =
            isZoomedIn ||
            ((photoViewController.scale ?? 1.0) - 1.0).abs() > 1e-3;
        if (event.scale == 1.0 &&
            !zoomedIn &&
            !isCTRLPressed &&
            !HardwareKeyboard.instance.isControlPressed) {
          smoothTo(0 - event.panDelta.dy);
        }
      },
      child: PhotoView.customChild(
        backgroundDecoration: BoxDecoration(color: context.colorScheme.surface),
        childSize: Size(width, height),
        minScale: 1.0,
        maxScale: _maxScale,
        strictScale: true,
        controller: photoViewController,
        onScaleUpdate: onScaleUpdate,
        child: SizedBox(width: width, height: height, child: widget),
      ),
    );
  }

  Widget buildBackground(BuildContext context) {
    return Column(
      children: [
        SizedBox(height: context.padding.top + 16),
        if (prepareToPrevChapter)
          ChapterSwipeIndicator(controller: scrollController, isPrev: true),
        const Spacer(),
        if (prepareToNextChapter)
          ChapterSwipeIndicator(controller: scrollController, isPrev: false),
        SizedBox(height: 36),
      ],
    );
  }
}
