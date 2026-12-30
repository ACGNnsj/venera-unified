part of 'reader.dart';

extension _ReaderSettingsMobile on _ReaderSettingsState {
  List<Widget> _mobileSlivers({
    required bool isEnabledSpecificSettings,
    required bool useDeviceSpecificSettings,
  }) {
    return [
      if (App.isMobile)
        SwitchSetting.reader(
          title: 'Keep screen on during automatic reading'.tl,
          preference: ReaderPreferences.autoReadingKeepScreenOn,
          onChanged: () => widget.onChanged?.call('autoReadingKeepScreenOn'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
      SliverAnimatedVisibility(
        visible: _usesMode((mode) => mode.startsWith('gallery')),
        child: SliderSetting.reader(
          title: "The number of pic in screen for landscape (Only Gallery Mode)"
              .tl,
          preference: ReaderPreferences.readerScreenPicNumberForLandscape,
          onChanged: () {
            _setState(() {});
            widget.onChanged?.call("readerScreenPicNumberForLandscape");
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible: _usesMode((mode) => mode.startsWith('gallery')),
        child: SliderSetting.reader(
          title:
              "The number of pic in screen for portrait (Only Gallery Mode)".tl,
          preference: ReaderPreferences.readerScreenPicNumberForPortrait,
          onChanged: () {
            widget.onChanged?.call("readerScreenPicNumberForPortrait");
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible:
            _usesMode((mode) => mode.startsWith('gallery')) &&
            (_value(ReaderPreferences.readerScreenPicNumberForLandscape) > 1 ||
                _value(ReaderPreferences.readerScreenPicNumberForPortrait) > 1),
        child: SwitchSetting.reader(
          title: "Show single image on first page".tl,
          preference: ReaderPreferences.showSingleImageOnFirstPage,
          onChanged: () {
            widget.onChanged?.call("showSingleImageOnFirstPage");
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible: _usesMode(
          (mode) =>
              mode.startsWith('continuous') || mode.startsWith('waterfall'),
        ),
        child: SliderSetting.reader(
          title: "Mouse scroll speed".tl,
          preference: ReaderPreferences.readerScrollSpeed,
          onChanged: () {
            widget.onChanged?.call("readerScrollSpeed");
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SwitchSetting.reader(
        title: 'Double tap to zoom'.tl,
        preference: ReaderPreferences.enableDoubleTapToZoom,
        onChanged: () {
          _setState(() {});
          widget.onChanged?.call('enableDoubleTapToZoom');
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SelectSetting.reader(
        title: 'Long press action'.tl,
        preference: ReaderPreferences.longPressAction,
        optionTranslation: {
          'zoom': 'Zoom image'.tl,
          'menu': 'Image actions'.tl,
          'autoReading': 'Start or stop automatic reading'.tl,
          'none': 'No action'.tl,
        },
        help: 'Hold an image still for 0.7 seconds, then release to open the menu. Swipe to cancel. On desktop, right-click the image.'
            .tl,
        onChanged: () {
          _setState(() {});
          widget.onChanged?.call('longPressAction');
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SliverAnimatedVisibility(
        visible:
            App.isMobile && _value(ReaderPreferences.longPressAction) == 'menu',
        child: SwitchSetting.reader(
          title: 'Vibrate on image long press'.tl,
          subtitle:
              'Feel a light vibration when you can release to open the menu.'
                  .tl,
          preference: ReaderPreferences.imageMenuHaptics,
          onChanged: () {
            widget.onChanged?.call('imageMenuHaptics');
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible: _value(ReaderPreferences.longPressAction) == 'zoom',
        child: SelectSetting.reader(
          title: "Long press zoom position".tl,
          preference: ReaderPreferences.longPressZoomPosition,
          optionTranslation: {
            "press": "Press position".tl,
            "center": "Screen center".tl,
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SelectSetting.reader(
        title: 'Translation target language'.tl,
        help: 'Used by the translate-page action in the reader'.tl,
        preference: ReaderPreferences.translationTargetLanguage,
        optionTranslation: {
          'en': 'English'.tl,
          'zh': 'Simplified Chinese'.tl,
          'zh-TW': 'Traditional Chinese'.tl,
        },
        onChanged: () {
          widget.onChanged?.call('translationTargetLanguage');
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SwitchSetting.reader(
        title: 'Limit image width'.tl,
        subtitle: 'When using Continuous(Top to Bottom) mode'.tl,
        preference: ReaderPreferences.limitImageWidth,
        onChanged: () {
          widget.onChanged?.call('limitImageWidth');
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SliverAnimatedVisibility(
        visible: _isVerticalFlowMode,
        child: SliderSetting.reader(
          title: 'Shrink strip comics (margin per side)'.tl,
          preference: ReaderPreferences.readerSideMargin,
          valueFormatter: (value) => '${value.toInt()}%',
          onChanged: () => widget.onChanged?.call('readerSideMargin'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible: _isVerticalFlowMode,
        child: SwitchSetting.reader(
          title: 'Crop white side borders'.tl,
          subtitle: 'Only changes Continuous and Waterfall display. Original images are kept.'
              .tl,
          preference: ReaderPreferences.cropWhiteBorders,
          onChanged: () => widget.onChanged?.call('cropWhiteBorders'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SwitchSetting.reader(
        title: 'Page margin'.tl,
        subtitle: 'Continuous mode keeps pages connected; margins stay beside the reading area.'
            .tl,
        preference: ReaderPreferences.readerPageMarginEnabled,
        onChanged: () {
          _setState(() {});
          widget.onChanged?.call('readerPageMarginEnabled');
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SliverAnimatedVisibility(
        visible: _value(ReaderPreferences.readerPageMarginEnabled) == true,
        child: SliderSetting.reader(
          title: 'Page margin size'.tl,
          preference: ReaderPreferences.readerPageMarginPercent,
          valueFormatter: (value) => '${value.toStringAsFixed(1)}%',
          onChanged: () => widget.onChanged?.call('readerPageMarginPercent'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible: _isVerticalFlowMode,
        child: SwitchSetting.reader(
          title: 'Split dual pages'.tl,
          subtitle:
              'Only applies to Continuous and Waterfall (Top to Bottom) modes'
                  .tl,
          preference: ReaderPreferences.splitDualPage,
          onChanged: () {
            _setState(() {});
            widget.onChanged?.call('splitDualPage');
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible:
            _isVerticalFlowMode &&
            _value(ReaderPreferences.splitDualPage) == true,
        child: SwitchSetting.reader(
          title: 'Swap split dual page order'.tl,
          subtitle: 'Turn this on when the split page order does not match the reading direction'
              .tl,
          preference: ReaderPreferences.splitDualPageInvert,
          onChanged: () {
            widget.onChanged?.call('splitDualPageInvert');
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
      SliverAnimatedVisibility(
        visible: _usesMode((mode) => mode == 'continuousTopToBottom'),
        child: SelectSetting.reader(
          title: 'Split wide pages'.tl,
          help: 'Cuts a landscape page, usually two pages scanned as one, down the middle and stacks the halves so each fills the screen width. For comics read right to left, choose "Right half on top".'
              .tl,
          preference: ReaderPreferences.splitWidePages,
          optionTranslation: {
            'off': 'Off'.tl,
            'rightFirst': 'Right half on top'.tl,
            'leftFirst': 'Left half on top'.tl,
          },
          onChanged: () => widget.onChanged?.call('splitWidePages'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ),
      ),
    ];
  }
}
