import 'dart:ui' as ui;

import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/preferences.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/reader_preference_store.dart';
import 'package:venera_unified/foundation/reader_border_crop.dart';
import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/code.dart';
import 'package:venera_unified/components/layout.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/reader/brightness.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/features/settings/reader_mode.dart';
import 'package:venera_unified/features/settings/reader_brightness.dart';
import 'package:venera_unified/features/settings/reader_image_save.dart';
import 'package:venera_unified/features/settings/upscale.dart';
import 'package:venera_unified/features/settings/image_translation.dart';
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_profile.dart';
import 'package:venera_unified/foundation/tv_reader_policy.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'package:venera_unified/features/reader/eink_ripple.dart';
import 'package:venera_unified/features/reader/settings_effects.dart';

class ReaderSettings extends StatefulWidget {
  const ReaderSettings({
    super.key,
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.currentReaderMode,
    this.isDetectingLayout,
    this.onDetectLayout,
    this.brightnessPreview,
    this.pageImage,
    this.onConfigureMenuLock,
    this.editManualCrop,
    this.isCropTargetCurrent,
    this.cropPreview,
  });

  final void Function(String key)? onChanged;
  final String? comicId;
  final String? comicSource;
  final String Function()? currentReaderMode;
  final bool Function()? isDetectingLayout;
  final Future<void> Function()? onDetectLayout;
  final ReaderBrightnessPreview? brightnessPreview;
  final Future<ui.Image?> Function()? pageImage;
  final VoidCallback? onConfigureMenuLock;
  final Future<ReaderBorderCrop?> Function(
    BuildContext context,
    ReaderBorderCrop crop,
  )?
  editManualCrop;
  final bool Function()? isCropTargetCurrent;
  final ReaderCropSettingsPreview? cropPreview;

  @override
  State<ReaderSettings> createState() => _ReaderSettingsState();
}

class _ReaderSettingsState extends SettingsSaveState<ReaderSettings> {
  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_refresh);
    // The ripple switch only shows on supported panels; refresh once the
    // probe completes (startup already probed, this is usually instant).
    EinkPanel.probeRipple().then((_) => _refresh());
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  ReaderPreferenceStore get _store => ReaderPreferenceStore(
    settings: appdata.settings,
    comicId: widget.comicId,
    sourceKey: widget.comicSource,
  );

  Widget? _comicCropSetting() {
    final comicId = widget.comicId;
    final sourceKey = widget.comicSource;
    final edit = widget.editManualCrop;
    if (comicId == null || sourceKey == null || edit == null) return null;
    final crop = appdata.settings.readerSettings(comicId, sourceKey).borderCrop;
    return SliverToBoxAdapter(
      child: ListTile(
        title: Text('Crop white borders'.tl),
        subtitle: Text(
          crop.mode == ReaderBorderCropMode.manual
              ? 'Left ${(crop.left * 100).round()}%, right ${(crop.right * 100).round()}%'
              : 'Automatic (native)'.tl,
        ),
        onTap: () async {
          final edited = await edit(context, crop);
          if (edited == null || !mounted) return;
          await appdata.updateSettings((draft) {
            draft.setReaderSetting(
              comicId,
              sourceKey,
              ReaderBorderCrop.overrideKey,
              edited.toStorage(),
            );
          });
          setState(() {});
          widget.onChanged?.call(ReaderBorderCrop.overrideKey);
        },
      ),
    );
  }

  T _value<T extends Object>(Preference<T> preference) {
    if (widget.comicId != null &&
        widget.comicSource != null &&
        identical(preference, ReaderPreferences.readerMode) &&
        widget.currentReaderMode != null) {
      return preference.normalize(widget.currentReaderMode!());
    }
    return _store.read(preference);
  }

  T _deviceValue<T extends Object>(Preference<T> preference) =>
      ReaderPreferenceStore(
        settings: appdata.settings,
        scope: ReaderPreferenceScope.device,
      ).read(preference);

  String get _activeReaderMode => _value(ReaderPreferences.readerMode);

  bool _usesMode(bool Function(String mode) matches) {
    if (matches(_activeReaderMode)) return true;
    if (widget.comicId != null ||
        _deviceValue(ReaderPreferences.autoReaderMode) != true) {
      return false;
    }
    return matches(_deviceValue(ReaderPreferences.pagedReaderMode)) ||
        matches(_deviceValue(ReaderPreferences.longStripReaderMode));
  }

  bool get _isVerticalFlowMode => _usesMode(
    (mode) => mode == 'waterfallTopToBottom' || mode == 'continuousTopToBottom',
  );

  bool _isChapterCommentsAtEndSupported() =>
      _value(ReaderPreferences.showChapterComments) == true &&
      _usesMode(
        (mode) => mode == 'galleryLeftToRight' || mode == 'galleryRightToLeft',
      );

  void _onShowChapterCommentsChanged() {
    setState(() {});
    widget.onChanged?.call('showChapterComments');
  }

  Future<bool> _saveScope(Object key, void Function(Settings) edit) {
    final target = (widget.comicId, widget.comicSource);
    return saveSetting(
      key,
      () => appdata.updateSettings(edit),
      onSaved: () => widget.onChanged?.call('readerMode'),
      isCurrent: () => target == (widget.comicId, widget.comicSource),
    );
  }

  Widget _modeSettings() => appdata.settings.tvLowMemoryEnabled
      ? ListTile(
          leading: const Icon(Icons.tv),
          title: Text('TV low-memory mode'.tl),
          subtitle: Text(
            'Single-page reading is active. Turn off TV low-memory mode to use other reading modes.'
                .tl,
          ),
        ).toSliver()
      : ReaderModeSettings(
          comicId: widget.comicId,
          sourceKey: widget.comicSource,
          currentMode: widget.currentReaderMode,
          isDetecting: widget.isDetectingLayout,
          onDetect: widget.onDetectLayout,
          onChanged: () {
            widget.onChanged?.call('readerMode');
            _refresh();
          },
        ).toSliver();

  @override
  Widget build(BuildContext context) {
    final comicId = widget.comicId;
    final sourceKey = widget.comicSource;
    final key = "$comicId@$sourceKey";

    final cropSetting = _comicCropSetting();
    final menuLockSetting = widget.onConfigureMenuLock == null
        ? null
        : SliverToBoxAdapter(
            child: ListTile(
              title: Text('Menu lock position'.tl),
              onTap: widget.onConfigureMenuLock,
            ),
          );

    bool isEnabledSpecificSettings =
        comicId != null &&
        appdata.settings.isComicSpecificSettingsEnabled(comicId, sourceKey);
    bool useDeviceSpecificSettings =
        !isEnabledSpecificSettings &&
        appdata.settings.isDeviceSpecificSettingsEnabled();

    return protectSettings(
      SmoothCustomScrollView(
        slivers: [
          SliverAppbar(title: Text("Reading".tl)),
          settingsSaveStatus.toSliver(),
          ?menuLockSetting,
          ?cropSetting,
          if (AppProfile.current.isTv)
            SwitchSetting.preference(
              title: 'TV low-memory mode'.tl,
              subtitle:
                  'Device-only: single page, one-page preloading, 64 MiB image cache and limited image decoding. Long strips and zoom may lose detail. Original files are not changed.'
                      .tl,
              preference: TvReaderPolicy.lowMemory,
              onChanged: () => widget.onChanged?.call('readerMode'),
            ).toSliver(),
          if (comicId != null) _modeSettings(),
          if (comicId != null && sourceKey != null)
            SliverMainAxisGroup(
              slivers: [
                SwitchListTile(
                  title: Text('Customize other settings for this comic'.tl),
                  value: isEnabledSpecificSettings,
                  onChanged: (b) {
                    _saveScope((comicId, sourceKey, 'scope'), (draft) {
                      draft.setEnabledComicSpecificSettings(
                        comicId,
                        sourceKey,
                        b,
                      );
                    });
                  },
                ).toSliver(),
                if (isEnabledSpecificSettings)
                  Center(
                    child: TextButton(
                      onPressed: () {
                        _saveScope((comicId, sourceKey, 'scope'), (draft) {
                          draft.resetComicReaderSettings(key);
                        });
                      },
                      child: Text('Reset all settings for this comic'.tl),
                    ),
                  ).toSliver(),
                Divider().toSliver(),
              ],
            ),
          if (comicId == null)
            SliverMainAxisGroup(
              slivers: [
                SwitchListTile(
                  title: Text("Enable device specific settings".tl),
                  value: useDeviceSpecificSettings,
                  onChanged: (b) {
                    _saveScope('deviceScope', (draft) {
                      draft.setEnabledDeviceSpecificSettings(b);
                    });
                  },
                ).toSliver(),
                if (useDeviceSpecificSettings)
                  Center(
                    child: TextButton(
                      onPressed: () {
                        _saveScope('deviceScope', (draft) {
                          draft.resetDeviceReaderSettings();
                        });
                      },
                      child: Text(
                        "Clear specific reader settings for this device".tl,
                      ),
                    ),
                  ).toSliver(),
                Divider().toSliver(),
              ],
            ),
          if (comicId == null) _modeSettings(),
          const Divider().toSliver(),
          SwitchSetting.reader(
            title: "Tap to turn Pages".tl,
            preference: ReaderPreferences.enableTapToTurnPages,
            onChanged: () {
              widget.onChanged?.call("enableTapToTurnPages");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Reverse tap to turn Pages".tl,
            preference: ReaderPreferences.reverseTapToTurnPages,
            onChanged: () {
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
            subtitle:
                "Flash the screen after page changes to reduce ghosting on E-Ink displays. Only applies to Gallery modes."
                    .tl,
            preference: ReaderPreferences.eInkRefreshEnabled,
            onChanged: () {
              setState(() {});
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
              subtitle:
                  "Use the system ripple effect when turning pages in gallery modes. Only works on supported e-ink panels."
                      .tl,
              preference: ReaderPreferences.eInkRipplePageTurn,
              onChanged: () {
                setState(() {});
                widget.onChanged?.call("eInkRipplePageTurn");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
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
                comicSource: isEnabledSpecificSettings
                    ? widget.comicSource
                    : null,
                useDeviceSettings: useDeviceSpecificSettings,
              ).toSliver(),
          ],
          SwitchSetting.reader(
            title: "Flash white screen on page turn".tl,
            subtitle:
                "Useful for reducing ghosting on e-ink screens. Only applies to paged modes."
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
              setState(() {});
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
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          if (_value(ReaderPreferences.autoScrollStyle) == 'smooth' &&
              !_value(ReaderPreferences.autoScrollSpeedPersist) &&
              !isEnabledSpecificSettings)
            _SessionAutoScrollSpeedSlider(
              onChanged: widget.onChanged,
            ).toSliver(),
          if (_value(ReaderPreferences.autoScrollStyle) == 'smooth' &&
              !isEnabledSpecificSettings)
            SwitchSetting.reader(
              title: 'Remember scroll speed'.tl,
              subtitle: 'Off keeps adjustments for this session only'.tl,
              preference: ReaderPreferences.autoScrollSpeedPersist,
              onChanged: () {
                if (!mounted) return;
                setState(() {});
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
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
            SliderSetting.reader(
              title: "Distance per scroll step".tl,
              preference: ReaderPreferences.autoScrollDistance,
              valueFormatter: (value) => '${value.toInt()} px',
              onChanged: () => widget.onChanged?.call('autoScrollDistance'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          ],
          SwitchSetting.reader(
            title: 'Continue automatically to the next chapter'.tl,
            preference: ReaderPreferences.autoReadingAcrossChapters,
            onChanged: () =>
                widget.onChanged?.call('autoReadingAcrossChapters'),
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: 'Skip unavailable images during automatic reading'.tl,
            subtitle:
                'Skip failed images at the normal pace; wait for loading images before continuing.'
                    .tl,
            preference: ReaderPreferences.autoReadingSkipUnavailableImages,
            onChanged: () {
              setState(() {});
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
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          if (App.isMobile)
            SwitchSetting.reader(
              title: 'Keep screen on during automatic reading'.tl,
              preference: ReaderPreferences.autoReadingKeepScreenOn,
              onChanged: () =>
                  widget.onChanged?.call('autoReadingKeepScreenOn'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          SliverAnimatedVisibility(
            visible: _usesMode((mode) => mode.startsWith('gallery')),
            child: SliderSetting.reader(
              title:
                  "The number of pic in screen for landscape (Only Gallery Mode)"
                      .tl,
              preference: ReaderPreferences.readerScreenPicNumberForLandscape,
              onChanged: () {
                setState(() {});
                widget.onChanged?.call("readerScreenPicNumberForLandscape");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible: _usesMode((mode) => mode.startsWith('gallery')),
            child: SliderSetting.reader(
              title:
                  "The number of pic in screen for portrait (Only Gallery Mode)"
                      .tl,
              preference: ReaderPreferences.readerScreenPicNumberForPortrait,
              onChanged: () {
                widget.onChanged?.call("readerScreenPicNumberForPortrait");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible:
                _usesMode((mode) => mode.startsWith('gallery')) &&
                (_value(ReaderPreferences.readerScreenPicNumberForLandscape) >
                        1 ||
                    _value(ReaderPreferences.readerScreenPicNumberForPortrait) >
                        1),
            child: SwitchSetting.reader(
              title: "Show single image on first page".tl,
              preference: ReaderPreferences.showSingleImageOnFirstPage,
              onChanged: () {
                widget.onChanged?.call("showSingleImageOnFirstPage");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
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
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SwitchSetting.reader(
            title: 'Double tap to zoom'.tl,
            preference: ReaderPreferences.enableDoubleTapToZoom,
            onChanged: () {
              setState(() {});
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
              'autoReading': 'Start or stop automatic reading'.tl,
              'none': 'No action'.tl,
            },
            onChanged: () {
              setState(() {});
              widget.onChanged?.call('longPressAction');
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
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
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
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
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible: _isVerticalFlowMode,
            child: SwitchSetting.reader(
              title: 'Crop white side borders'.tl,
              subtitle:
                  'Only changes Continuous and Waterfall display. Original images are kept.'
                      .tl,
              preference: ReaderPreferences.cropWhiteBorders,
              onChanged: () => widget.onChanged?.call('cropWhiteBorders'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SwitchSetting.reader(
            title: 'Page margin'.tl,
            subtitle:
                'Continuous mode keeps pages connected; margins stay beside the reading area.'
                    .tl,
            preference: ReaderPreferences.readerPageMarginEnabled,
            onChanged: () {
              setState(() {});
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
              onChanged: () =>
                  widget.onChanged?.call('readerPageMarginPercent'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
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
                setState(() {});
                widget.onChanged?.call('splitDualPage');
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible:
                _isVerticalFlowMode &&
                _value(ReaderPreferences.splitDualPage) == true,
            child: SwitchSetting.reader(
              title: 'Swap split dual page order'.tl,
              subtitle:
                  'Turn this on when the split page order does not match the reading direction'
                      .tl,
              preference: ReaderPreferences.splitDualPageInvert,
              onChanged: () {
                widget.onChanged?.call('splitDualPageInvert');
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          SliverAnimatedVisibility(
            visible: _usesMode((mode) => mode == 'continuousTopToBottom'),
            child: SelectSetting.reader(
              title: 'Split wide pages'.tl,
              help:
                  'Cuts a landscape page, usually two pages scanned as one, down the middle and stacks the halves so each fills the screen width. For comics read right to left, choose "Right half on top".'
                      .tl,
              preference: ReaderPreferences.splitWidePages,
              optionTranslation: {
                'off': 'Off'.tl,
                'rightFirst': 'Right half on top'.tl,
                'leftFirst': 'Left half on top'.tl,
              },
              onChanged: () => widget.onChanged?.call('splitWidePages'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          if (App.isAndroid)
            SwitchSetting.reader(
              title: 'Turn page by volume keys'.tl,
              preference: ReaderPreferences.enableTurnPageByVolumeKey,
              onChanged: () {
                widget.onChanged?.call('enableTurnPageByVolumeKey');
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          SwitchSetting.reader(
            title: "Display time & battery info in reader".tl,
            preference: ReaderPreferences.enableClockAndBatteryInfoInReader,
            onChanged: () {
              widget.onChanged?.call("enableClockAndBatteryInfoInReader");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Show system status bar".tl,
            preference: ReaderPreferences.showSystemStatusBar,
            onChanged: () {
              widget.onChanged?.call("showSystemStatusBar");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (App.isMobile)
            SwitchSetting.reader(
              title: "Keep screen on while reading".tl,
              preference: ReaderPreferences.readerKeepScreenOn,
              onChanged: () {
                widget.onChanged?.call("readerKeepScreenOn");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          SelectSetting.reader(
            title: "Quick collect image".tl,
            preference: ReaderPreferences.quickCollectImage,
            optionTranslation: {
              "No": "Not enable".tl,
              "DoubleTap": "Double Tap".tl,
              "Swipe": "Swipe".tl,
            },
            onChanged: () {
              widget.onChanged?.call("quickCollectImage");
            },
            help:
                "On the image browsing page, you can quickly collect images by sliding horizontally or vertically according to your reading mode"
                    .tl,
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          CallbackSetting(
            title: "Custom Image Processing".tl,
            callback: () => context.to(() => _CustomImageProcessing()),
            actionTitle: "Edit".tl,
          ).toSliver(),
          CallbackSetting(
            title: "Image Translation (Dynamic)".tl,
            callback: () => context.to(() => const ImageTranslationSettings()),
            actionTitle: "Edit".tl,
          ).toSliver(),
          CallbackSetting(
            title: "Image Upscaling".tl,
            callback: () =>
                context.to(() => UpscaleSetting(pageImage: widget.pageImage)),
            actionTitle: "Edit".tl,
          ).toSliver(),
          SliderSetting.reader(
            title: "Number of images preloaded".tl,
            preference: ReaderPreferences.preloadImageCount,
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Show Page Number".tl,
            preference: ReaderPreferences.showPageNumberInReader,
            onChanged: () {
              widget.onChanged?.call("showPageNumberInReader");
            },
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: 'Show image pixel dimensions'.tl,
            preference: ReaderPreferences.showImageDimensions,
            onChanged: () => widget.onChanged?.call('showImageDimensions'),
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          SwitchSetting.reader(
            title: "Show Chapter Comments".tl,
            preference: ReaderPreferences.showChapterComments,
            onChanged: _onShowChapterCommentsChanged,
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (_usesMode((mode) => mode == 'waterfallTopToBottom'))
            SwitchSetting.reader(
              title: 'Show chapter boundary hints'.tl,
              preference: ReaderPreferences.showChapterDividers,
              onChanged: () => widget.onChanged?.call('showChapterDividers'),
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
          SliverAnimatedVisibility(
            visible: _isChapterCommentsAtEndSupported(),
            child: SwitchSetting.reader(
              title: "Show Comments at Chapter End".tl,
              preference: ReaderPreferences.showChapterCommentsAtEnd,
              onChanged: () {
                widget.onChanged?.call("showChapterCommentsAtEnd");
              },
              comicId: isEnabledSpecificSettings ? widget.comicId : null,
              comicSource: isEnabledSpecificSettings
                  ? widget.comicSource
                  : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ),
          ),
          const ReaderImageSaveSetting().toSliver(),
        ],
      ),
    );
  }
}

class _CustomImageProcessing extends StatefulWidget {
  const _CustomImageProcessing();

  @override
  State<_CustomImageProcessing> createState() => __CustomImageProcessingState();
}

class __CustomImageProcessingState
    extends SettingsSaveState<_CustomImageProcessing> {
  var current = '';

  @override
  void initState() {
    super.initState();
    current = GlobalPreferenceStore(
      appdata.settings,
    ).read(ImageProcessingPreferences.script);
  }

  void _saveCode(String value) {
    if (!acceptsSettingsChanges) return;
    current = value;
    saveSetting(
      ImageProcessingPreferences.script.key,
      () => appdata.updateSettings((draft) {
        GlobalPreferenceStore(
          draft,
        ).write(ImageProcessingPreferences.script, value);
      }),
    );
  }

  int resetKey = 0;

  @override
  Widget build(BuildContext context) {
    return protectSettings(
      Scaffold(
        appBar: Appbar(
          title: Text("Custom Image Processing".tl),
          actions: [
            settingsSaveStatus,
            TextButton(
              onPressed: () {
                if (!acceptsSettingsChanges) return;
                _saveCode(defaultCustomImageProcessing);
                resetKey++;
                setState(() {});
              },
              child: Text("Reset".tl),
            ),
          ],
        ),
        body: Column(
          children: [
            SwitchSetting(
              title: "Enable".tl,
              settingKey: ImageProcessingPreferences.enabled.key,
              preference: ImageProcessingPreferences.enabled,
            ),
            Expanded(
              child: Container(
                margin: EdgeInsets.all(8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: context.colorScheme.outlineVariant),
                ),
                child: SizedBox.expand(
                  child: CodeEditor(
                    key: ValueKey(resetKey),
                    initialValue: current,
                    onChanged: _saveCode,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Session-only auto-scroll speed slider. Visible when the global
/// [ReaderPreferences.autoScrollSpeedPersist] switch is off; writes to
/// [AutoScrollSession] only and never touches the stored preference.
class _SessionAutoScrollSpeedSlider extends StatefulWidget {
  const _SessionAutoScrollSpeedSlider({this.onChanged});

  final void Function(String key)? onChanged;

  @override
  State<_SessionAutoScrollSpeedSlider> createState() =>
      _SessionAutoScrollSpeedSliderState();
}

class _SessionAutoScrollSpeedSliderState
    extends State<_SessionAutoScrollSpeedSlider> {
  @override
  Widget build(BuildContext context) {
    final preference = ReaderPreferences.autoScrollSpeed;
    final stored = ReaderPreferenceStore(
      settings: appdata.settings,
    ).read(preference).toDouble();
    final value = (AutoScrollSession.speedPx ?? stored).clamp(
      preference.min,
      preference.max,
    );
    return ListTile(
      title: Text("Automatic scroll speed".tl, softWrap: true, maxLines: 2),
      trailing: Text('${value.toInt()} px/s'),
      subtitle: Slider(
        value: value,
        min: preference.min,
        max: preference.max,
        divisions: ((preference.max - preference.min) / preference.step)
            .toInt(),
        onChanged: (next) {
          setState(() {
            AutoScrollSession.speedPx = next;
          });
          widget.onChanged?.call('autoScrollSpeed');
        },
      ),
    );
  }
}
