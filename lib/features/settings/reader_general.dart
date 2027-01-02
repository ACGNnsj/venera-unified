part of 'reader.dart';

extension _ReaderSettingsGeneral on _ReaderSettingsState {
  void _editTapGrid({
    required bool isEnabledSpecificSettings,
    required bool useDeviceSpecificSettings,
    required TapGridProfile defaultGrid,
    required TapGridTransform transform,
  }) {
    if (!acceptsSettingsChanges) return;
    final comicId = isEnabledSpecificSettings ? widget.comicId : null;
    final sourceKey = isEnabledSpecificSettings ? widget.comicSource : null;
    final ReaderPreferenceScope scope;
    if (comicId != null) {
      scope = ReaderPreferenceScope.comic;
    } else if (useDeviceSpecificSettings) {
      scope = ReaderPreferenceScope.device;
    } else {
      scope = ReaderPreferenceScope.global;
    }
    final target = (widget.comicId, widget.comicSource);
    saveSetting(
      (TapGridProfile.settingKey, scope, comicId, sourceKey),
      () => appdata.updateSettings((draft) {
        final store = ReaderPreferenceStore(
          settings: draft,
          scope: scope,
          comicId: comicId,
          sourceKey: sourceKey,
        );
        final raw = store.read(ReaderPreferences.tapZoneGrid);
        final latest = TapGridProfile.parse(raw) ?? defaultGrid;
        final next = transform(latest);
        if (next == null) return;
        store.write(ReaderPreferences.tapZoneGrid, next.encode());
      }),
      onSaved: () {
        if (mounted) _setState(() {});
        widget.onChanged?.call(TapGridProfile.settingKey);
      },
      isCurrent: () => (widget.comicId, widget.comicSource) == target,
    );
  }

  List<Widget> _generalSlivers({
    required bool isEnabledSpecificSettings,
    required bool useDeviceSpecificSettings,
  }) {
    final rawGrid = _value(ReaderPreferences.tapZoneGrid);
    final gridProfile = TapGridProfile.parse(rawGrid);
    final gridEnabled = gridProfile?.enabled == true;
    final defaultGrid = TapGridProfile.defaults(
      _value(ReaderPreferences.readerMode),
      tapToTurn: _value(ReaderPreferences.enableTapToTurnPages),
      reverse: _value(ReaderPreferences.reverseTapToTurnPages),
    );
    return [
      if (widget.comicId == null)
        SwitchSetting.preference(
          title: 'Tap comics to read directly'.tl,
          preference: AppPreferences.directOpenComic,
        ).toSliver(),
      ReaderTapGridSetting(
        profile: gridProfile,
        defaultProfile: defaultGrid,
        onEdit: (transform) => _editTapGrid(
          isEnabledSpecificSettings: isEnabledSpecificSettings,
          useDeviceSpecificSettings: useDeviceSpecificSettings,
          defaultGrid: defaultGrid,
          transform: transform,
        ),
      ).toSliver(),
      if (!gridEnabled)
        SwitchSetting.reader(
          title: "Tap to turn Pages".tl,
          preference: ReaderPreferences.enableTapToTurnPages,
          onChanged: () {
            _setState(() {});
            widget.onChanged?.call("enableTapToTurnPages");
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
      if (!gridEnabled)
        SwitchSetting.reader(
          title: "Reverse tap to turn Pages".tl,
          preference: ReaderPreferences.reverseTapToTurnPages,
          onChanged: () {
            _setState(() {});
            widget.onChanged?.call("reverseTapToTurnPages");
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
      SwitchSetting.reader(
        title: "Page animation".tl,
        preference: ReaderPreferences.enablePageAnimation,
        onChanged: () {
          widget.onChanged?.call("enablePageAnimation");
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      ReaderBrightnessSetting(
        comicId: widget.comicId,
        sourceKey: widget.comicSource,
        preview: widget.brightnessPreview,
        onChanged: widget.onChanged,
      ).toSliver(),
      SwitchSetting.reader(
        title: "E-Ink display refresh".tl,
        subtitle: "Flash the screen after page changes to reduce ghosting on E-Ink displays. Only applies to Gallery modes."
            .tl,
        preference: ReaderPreferences.eInkRefreshEnabled,
        onChanged: () {
          _setState(() {});
          widget.onChanged?.call("eInkRefreshEnabled");
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SliverAnimatedVisibility(
        visible: _value(ReaderPreferences.eInkRefreshEnabled) == true,
        child: Column(
          children: [
            SliderSetting.reader(
              title: "Refresh flash duration".tl,
              preference: ReaderPreferences.eInkRefreshDuration,
              valueFormatter: (value) => '${value.toInt()} ms',
              onChanged: () {
                widget.onChanged?.call("eInkRefreshDuration");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
            SliderSetting.reader(
              title: "Refresh interval".tl,
              preference: ReaderPreferences.eInkRefreshInterval,
              valueFormatter: (value) => value.toInt().toString(),
              onChanged: () {
                widget.onChanged?.call("eInkRefreshInterval");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
            SelectSetting.reader(
              title: "Refresh flash style".tl,
              preference: ReaderPreferences.eInkRefreshStyle,
              optionTranslation: {
                "black": "Black".tl,
                "white": "White".tl,
                "whiteThenBlack": "White then black".tl,
              },
              onChanged: () {
                widget.onChanged?.call("eInkRefreshStyle");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ],
        ),
      ),
      if (EinkPanel.rippleSupported) ...[
        SwitchSetting.reader(
          title: "Ripple page turn".tl,
          subtitle: "Use the system ripple effect when turning pages in gallery modes. Only works on supported e-ink panels."
              .tl,
          preference: ReaderPreferences.eInkRipplePageTurn,
          onChanged: () {
            _setState(() {});
            widget.onChanged?.call("eInkRipplePageTurn");
          },
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
        if (_value(ReaderPreferences.eInkRipplePageTurn) == true)
          SelectSetting.reader(
            title: "Ripple speed".tl,
            preference: ReaderPreferences.eInkRippleSpeed,
            optionTranslation: {
              "slower": "Slower".tl,
              "standard": "Standard".tl,
              "faster": "Faster".tl,
            },
            onChanged: () {
              widget.onChanged?.call("eInkRippleSpeed");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
      ],
      SwitchSetting.reader(
        title: "Flash white screen on page turn".tl,
        subtitle: "Useful for reducing ghosting on e-ink screens. Only applies to paged modes."
            .tl,
        preference: ReaderPreferences.flashOnPageTurn,
        onChanged: () {
          widget.onChanged?.call("flashOnPageTurn");
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SliderSetting.reader(
        title: "Auto page turning interval (gallery)".tl,
        preference: ReaderPreferences.autoPageTurningInterval,
        valueFormatter: (value) => '${value.toInt()} s',
        onChanged: () => widget.onChanged?.call('autoPageTurningInterval'),
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SelectSetting.reader(
        title: 'Automatic scrolling (continuous and waterfall)'.tl,
        preference: ReaderPreferences.autoScrollStyle,
        optionTranslation: {
          'smooth': 'Smooth scrolling'.tl,
          'stepped': 'Step scrolling'.tl,
        },
        onChanged: () {
          _setState(() {});
          widget.onChanged?.call('autoScrollStyle');
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      if (_value(ReaderPreferences.autoScrollStyle) == 'smooth' &&
          (_value(ReaderPreferences.autoScrollSpeedPersist) ||
              isEnabledSpecificSettings))
        SliderSetting.reader(
          title: "Automatic scroll speed".tl,
          preference: ReaderPreferences.autoScrollSpeed,
          valueFormatter: (value) => '${value.toInt()} px/s',
          onChanged: () => widget.onChanged?.call('autoScrollSpeed'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
      if (_value(ReaderPreferences.autoScrollStyle) == 'smooth' &&
          !_value(ReaderPreferences.autoScrollSpeedPersist) &&
          !isEnabledSpecificSettings)
        _SessionAutoScrollSpeedSlider(onChanged: widget.onChanged).toSliver(),
      if (_value(ReaderPreferences.autoScrollStyle) == 'smooth' &&
          !isEnabledSpecificSettings)
        SwitchSetting.reader(
          title: 'Remember scroll speed'.tl,
          subtitle: 'Off keeps adjustments for this session only'.tl,
          preference: ReaderPreferences.autoScrollSpeedPersist,
          onChanged: () {
            if (!mounted) return;
            _setState(() {});
            widget.onChanged?.call('autoScrollSpeedPersist');
          },
        ).toSliver(),
      if (_value(ReaderPreferences.autoScrollStyle) == 'stepped') ...[
        SliderSetting.reader(
          title: "Scroll steps per second".tl,
          preference: ReaderPreferences.autoScrollFrequency,
          valueFormatter: (value) => '${value.toInt()} /s',
          onChanged: () => widget.onChanged?.call('autoScrollFrequency'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
        SliderSetting.reader(
          title: "Distance per scroll step".tl,
          preference: ReaderPreferences.autoScrollDistance,
          valueFormatter: (value) => '${value.toInt()} px',
          onChanged: () => widget.onChanged?.call('autoScrollDistance'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
      ],
      SwitchSetting.reader(
        title: 'Continue automatically to the next chapter'.tl,
        preference: ReaderPreferences.autoReadingAcrossChapters,
        onChanged: () => widget.onChanged?.call('autoReadingAcrossChapters'),
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      SwitchSetting.reader(
        title: 'Skip unavailable images during automatic reading'.tl,
        subtitle: 'Skip failed images at the normal pace; wait for loading images before continuing.'
            .tl,
        preference: ReaderPreferences.autoReadingSkipUnavailableImages,
        onChanged: () {
          _setState(() {});
          widget.onChanged?.call('autoReadingSkipUnavailableImages');
        },
        comicId: isEnabledSpecificSettings ? widget.comicId : null,
        comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
        useDeviceSettings: useDeviceSpecificSettings,
      ).toSliver(),
      if (_value(ReaderPreferences.autoReadingSkipUnavailableImages))
        SliderSetting.reader(
          title: 'Wait for loading images (seconds)'.tl,
          preference: ReaderPreferences.autoReadingImageWaitSeconds,
          valueFormatter: (value) => '${value.toInt()} s',
          onChanged: () =>
              widget.onChanged?.call('autoReadingImageWaitSeconds'),
          comicId: isEnabledSpecificSettings ? widget.comicId : null,
          comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
          useDeviceSettings: useDeviceSpecificSettings,
        ).toSliver(),
    ];
  }
}
