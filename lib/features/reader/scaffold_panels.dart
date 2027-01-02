part of 'scaffold.dart';

/// Per-comic image-translation switch, next to the page-translation action.
///
/// Turning it on swaps the reader to stored translations (providers pick the
/// key up on rebuild) and schedules background translation for displayed
/// pages; turning it off falls back to the originals. Failures retry with
/// backoff on rebuild, so no manual retry is exposed. The icon is tinted
/// while on, and the tooltip warns when the source-language OCR models are
/// not downloaded yet.
class _TranslationToggle extends StatelessWidget {
  const _TranslationToggle({required this.data, required this.update});

  final ReaderShellData data;
  final VoidCallback update;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        ImageTranslationService.instance,
        TranslationModelStore.instance,
        appdata.settings,
      ]),
      builder: (context, _) {
        final enabled = ImageTranslationService.isEnabledForComic(
          data.comicId,
          data.sourceKey,
        );
        var ready = true;
        if (enabled) {
          final config = TranslationConfig.of(data.comicId, data.sourceKey);
          ready = ImageTranslationService.isReadyForLang(config.sourceLang);
        }
        final scheme = context.colorScheme;
        return Tooltip(
          message: !enabled
              ? "Image translation off".tl
              : ready
              ? "Image translation on".tl
              : "Translation models missing".tl,
          child: IconButton(
            icon: Icon(
              Icons.translate,
              color: !enabled
                  ? null
                  : ready
                  ? scheme.primary
                  : scheme.error,
            ),
            onPressed: () {
              ImageTranslationService.setEnabledForComic(
                data.comicId,
                data.sourceKey,
                !enabled,
              );
              update();
            },
          ),
        );
      },
    );
  }
}

extension _ReaderScaffoldPanels on ReaderScaffoldState {
  Widget _menuRegion({required bool visible, required Widget child}) =>
      ExcludeFocus(
        excluding: !visible,
        child: ExcludeSemantics(
          excluding: !visible,
          child: IgnorePointer(
            ignoring: !visible,
            child: TickerMode(enabled: visible, child: child),
          ),
        ),
      );

  Widget _buildBrightnessOverlay() {
    final inputs = (
      _brightnessChanges,
      widget.readBrightnessSettings,
      widget.data.preferences.readerBrightnessEnabled,
      widget.data.preferences.readerBrightness,
    );
    if (_brightnessOverlay != null && _brightnessOverlayInputs == inputs) {
      return _brightnessOverlay!;
    }
    _brightnessOverlayInputs = inputs;
    return _brightnessOverlay = ListenableBuilder(
      listenable: _brightnessChanges,
      builder: (context, _) {
        // The live settings listener remains active between page reports.
        final settings = _brightnessSettings;
        return ReaderBrightnessOverlay(
          enabled:
              _brightnessPreview.enabled ?? settings.readerBrightnessEnabled,
          brightness:
              _brightnessPreview.brightness ?? settings.readerBrightness,
        );
      },
    );
  }

  Widget buildTop({double blur = 15}) {
    final showComments = shouldShowChapterComments();
    final inputs = (
      widget.data.comicId,
      widget.data.sourceKey,
      widget.data.title,
      widget.data.chapterTitle,
      showComments,
      widget.imageWork,
      widget.onDiagnostics != null,
      widget.onTranslatePage != null,
      widget.subtitleControls?.key,
      appLocale,
      blur,
    );
    if (_topBar != null && _topBarInputs == inputs) return _topBar!;
    _topBarInputs = inputs;
    return _topBar = ReaderTopBar(
      blur: blur,
      title: widget.data.title,
      chapterTitle: widget.data.chapterTitle,
      onBack: () => unawaited(widget.onExit()),
      actions: [
        ReaderRetryImagesButton(retries: _imageRetries),
        ?widget.subtitleControls,
        if (widget.onDiagnostics != null &&
            widget.imageWork.diagnostics != null)
          ListenableBuilder(
            listenable: widget.imageWork.diagnostics!,
            builder: (context, _) => Tooltip(
              message: widget.imageWork.diagnostics!.isRecording
                  ? 'Stop and review'.tl
                  : 'Reading diagnostics'.tl,
              child: IconButton(
                icon: Icon(
                  widget.imageWork.diagnostics!.isRecording
                      ? Icons.stop_circle_outlined
                      : Icons.speed,
                ),
                onPressed: () {
                  if (_isOpen) openOrClose();
                  widget.onDiagnostics!();
                },
              ),
            ),
          ),
        if (showComments)
          Tooltip(
            message: "Chapter Comments".tl,
            child: IconButton(
              icon: const Icon(Icons.comment),
              onPressed: openChapterComments,
            ),
          ),
        Tooltip(
          message: 'Lock reader menu'.tl,
          child: IconButton(
            key: const ValueKey('reader-menu-lock'),
            icon: const Icon(Icons.lock_outline),
            onPressed: lockMenu,
          ),
        ),
        _TranslationToggle(data: widget.data, update: update),
        if (widget.onTranslatePage != null)
          Tooltip(
            message: "Translate page".tl,
            child: IconButton(
              icon: const Icon(Icons.document_scanner_outlined),
              onPressed: () => unawaited(widget.onTranslatePage!(context)),
            ),
          ),
        Tooltip(
          message: "Settings".tl,
          child: IconButton(
            icon: const Icon(Icons.settings),
            onPressed: openSetting,
          ),
        ),
      ],
    );
  }

  ReaderImageFavoriteController
  _createFavorites() => ReaderImageFavoriteController(
    work: widget.imageWork,
    onChanged: () {
      // Keep background status reads available to quick collection. Only
      // visible controls need repainting; invalidation still rebinds a query.
      if (mounted &&
          (isOpen ||
              _favorites.status == ReaderImageFavoriteStatus.unavailable)) {
        update();
      }
    },
    cancelSelection: _selectionOverlay.cancel,
    onUnsupported: () => showToast(
      message: 'Local comic collection is not supported at present'.tl,
      context: context,
    ),
    onResult: (result) => showToast(
      message: switch (result) {
        ImageFavoriteResult.protectedCover =>
          'The cover cannot be uncollected here'.tl,
        ImageFavoriteResult.chapterOrderChanged =>
          'The chapter order of the comic may have changed, temporarily not supported for collection'
              .tl,
        ImageFavoriteResult.collected => 'Successfully collected'.tl,
        ImageFavoriteResult.uncollected => 'Uncollected the image'.tl,
      },
      context: context,
      seconds: 1,
    ),
    onError: (error, stack) {
      Log.error('Image Favorite', error, stack);
      showToast(message: error.toString(), context: context, seconds: 1);
    },
  );

  Widget buildBottom({double blur = 15}) {
    _favorites.bind(widget.createFavoriteQuery());
    return _buildBottom(blur: blur);
  }

  Widget buildBrightnessPanel() => _brightnessPanel ??= SettingsSaveScope(
    work: widget.imageWork,
    child: ReaderBrightnessSetting(
      comicId: widget.data.comicId,
      sourceKey: widget.data.sourceKey,
      preview: _brightnessPreview,
      panel: true,
      onChanged: _onSettingChanged,
    ),
  );

  Widget _buildInformation() {
    final preferences = widget.data.preferences;
    final progress = widget.progress;
    final showPage = preferences.showPageNumberInReader && progress.maxPage > 0;
    final showStatus = preferences.enableClockAndBatteryInfoInReader;
    if (!showPage && !showStatus) return const SizedBox.shrink();
    final padding = context.padding;
    return Positioned(
      bottom: 13 + padding.bottom,
      left: 25 + padding.left,
      right: 25 + padding.right,
      child: IgnorePointer(
        child: OverflowBar(
          alignment: showPage
              ? MainAxisAlignment.spaceBetween
              : MainAxisAlignment.end,
          spacing: 12,
          overflowSpacing: 4,
          overflowAlignment: OverflowBarAlignment.end,
          children: [
            if (showPage)
              ReaderPageInfo(
                page: progress.page,
                maxPage: progress.maxPage,
                chapterTitle: widget.data.hasChapters
                    ? widget.data.chapterTitle ?? 'E${progress.chapter}'
                    : null,
              ),
            if (showStatus)
              const ReaderStatusInfo(
                key: ValueKey('reader-status-information'),
              ),
          ],
        ),
      ),
    );
  }

  void _applySystemUiMode() {
    widget.onSystemUiChanged(_isOpen);
  }

  Future<Offset?> _showSelectImageOverlay() {
    // The menu (and its sidebar pause) is already closed here, so hold auto
    // reading across the overlay the same way the sidebar does.
    final releasePause = widget.acquireSidebarPause();
    if (_isOpen) openOrClose();
    return _selectionOverlay.show(context).whenComplete(releasePause);
  }
}
