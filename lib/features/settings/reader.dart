import 'dart:ui' as ui;

import 'package:venera_unified/features/settings/settings_search_scope.dart';

import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/preferences.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/reader_preference_store.dart';
import 'package:venera_unified/foundation/reader_border_crop.dart';
import 'package:venera_unified/foundation/tap_grid.dart';
import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/code.dart';
import 'package:venera_unified/components/layout.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/components/slider_overlay.dart';
import 'package:venera_unified/features/reader/brightness.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/features/settings/reader_mode.dart';
import 'package:venera_unified/features/settings/reader_tap_grid.dart';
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

part 'reader_general.dart';
part 'reader_mobile.dart';

class ReaderSettings extends StatefulWidget {
  const ReaderSettings({
    super.key,
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.sourceName,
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
  final String? sourceName;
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
  void _setState(VoidCallback fn) => setState(fn);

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

  ({String source, int? count})? _preloadPreview;
  int _preloadRevision = 0;

  Future<void> _saveSourcePreload(String source, int? count) async {
    if (!acceptsSettingsChanges || widget.comicSource != source) return;
    final revision = ++_preloadRevision;
    setState(() => _preloadPreview = (source: source, count: count));
    await saveSetting(
      (source, ReaderPreferences.preloadImageCount.key),
      () => appdata.updateSettings(
        (draft) => draft.setSourcePreloadCount(source, count),
      ),
      onSaved: () =>
          widget.onChanged?.call(ReaderPreferences.preloadImageCount.key),
      isCurrent: () =>
          widget.comicSource == source && revision == _preloadRevision,
    );
    if (mounted && revision == _preloadRevision) {
      setState(() => _preloadPreview = null);
    }
  }

  Widget _sourcePreloadControl(String sourceKey, String sourceName) {
    const preference = ReaderPreferences.preloadImageCount;
    final preview = _preloadPreview;
    final count = preview != null && preview.source == sourceKey
        ? preview.count
        : appdata.settings.sourcePreloadCount(sourceKey);
    final label = 'Customize preloading for @source'.tlParams({
      'source': sourceName,
    });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const ValueKey('source-preload-toggle'),
          title: Text(label),
          value: count != null,
          onChanged: (enabled) => _saveSourcePreload(
            sourceKey,
            enabled ? _deviceValue(preference).toInt() : null,
          ),
        ),
        if (count != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 16, end: 24),
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    label: label,
                    child: Slider(
                      key: const ValueKey('source-preload-count'),
                      value: count.toDouble(),
                      min: preference.min,
                      max: preference.max,
                      divisions:
                          ((preference.max - preference.min) / preference.step)
                              .round(),
                      label: count.toString(),
                      onChanged: (value) =>
                          _saveSourcePreload(sourceKey, value.round()),
                    ).withLocalOverlay(),
                  ),
                ),
                Text(count.toString()),
              ],
            ),
          ),
      ],
    );
  }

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
    final sourceName = widget.sourceName?.trim();
    final hasReaderSource =
        comicId != null &&
        sourceKey != null &&
        sourceKey.isNotEmpty &&
        sourceKey != 'local' &&
        sourceName != null &&
        sourceName.isNotEmpty;
    final showSourcePreload =
        hasReaderSource && !appdata.settings.tvLowMemoryEnabled;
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
        cacheExtent: SettingsSearchScope.cacheExtentOf(context),
        slivers: [
          SliverAppbar(title: Text("Reading".tl)),
          settingsSaveStatus.toSliver(),
          ?menuLockSetting,
          ?cropSetting,
          if (AppProfile.current.isTv)
            SwitchSetting.preference(
              title: 'TV low-memory mode'.tl,
              subtitle: 'Device-only: single page, one-page preloading, 64 MiB image cache and limited image decoding. Long strips and zoom may lose detail. Original files are not changed.'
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
          ..._generalSlivers(
            isEnabledSpecificSettings: isEnabledSpecificSettings,
            useDeviceSpecificSettings: useDeviceSpecificSettings,
          ),
          ..._mobileSlivers(
            isEnabledSpecificSettings: isEnabledSpecificSettings,
            useDeviceSpecificSettings: useDeviceSpecificSettings,
          ),
          if (App.isAndroid && widget.comicId == null) ...[
            SwitchSetting.preference(
              title: 'Scroll interface with volume keys'.tl,
              preference: AppPreferences.interfaceVolumeKeys,
              onChanged: () => setState(() {}),
            ).toSliver(),
            if (GlobalPreferenceStore(appdata.settings)
                .read(AppPreferences.interfaceVolumeKeys))
              SwitchSetting.preference(
                title: 'Hold Volume Up to go back'.tl,
                preference: AppPreferences.volumeUpLongPressBack,
              ).toSliver(),
          ],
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
            help: "On the image browsing page, you can quickly collect images by sliding horizontally or vertically according to your reading mode"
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
            title: !showSourcePreload
                ? "Number of images preloaded".tl
                : isEnabledSpecificSettings
                ? 'Images preloaded for this comic'.tl
                : useDeviceSpecificSettings
                ? 'Images preloaded on this device'.tl
                : 'Default number of images preloaded'.tl,
            preference: ReaderPreferences.preloadImageCount,
            valueFormatter: (value) => value.toInt().toString(),
            onChanged: () =>
                widget.onChanged?.call(ReaderPreferences.preloadImageCount.key),
            comicId: isEnabledSpecificSettings ? widget.comicId : null,
            comicSource: isEnabledSpecificSettings ? widget.comicSource : null,
            useDeviceSettings: useDeviceSpecificSettings,
          ).toSliver(),
          if (showSourcePreload)
            _sourcePreloadControl(sourceKey, sourceName).toSliver(),
          if (hasReaderSource)
            SwitchListTile(
              key: const ValueKey('source-image-auto-retry'),
              title: Text(
                'Automatically retry failed images for @source'.tlParams({
                  'source': sourceName,
                }),
              ),
              subtitle: Text(
                'Includes preloaded images. You can still retry manually.'.tl,
              ),
              value: appdata.settings.sourceImageAutoRetry(sourceKey),
              onChanged: (enabled) => saveSetting(
                (sourceKey, 'sourceImageAutoRetry'),
                () => appdata.updateSettings(
                  (draft) => draft.setSourceImageAutoRetry(sourceKey, enabled),
                ),
                isCurrent: () => widget.comicSource == sourceKey,
              ),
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
          if (comicId == null || sourceKey == 'local')
            SwitchSetting.reader(
              title: 'External comic subtitles (experimental)'.tl,
              subtitle: 'Load ACBF subtitles for local comics from the reader toolbar.'
                  .tl,
              preference: ReaderPreferences.externalSubtitles,
              onChanged: () => widget.onChanged?.call('externalSubtitles'),
              comicId: isEnabledSpecificSettings ? comicId : null,
              comicSource: isEnabledSpecificSettings ? sourceKey : null,
              useDeviceSettings: useDeviceSpecificSettings,
            ).toSliver(),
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
    current = GlobalPreferenceStore(appdata.settings)
        .read(ImageProcessingPreferences.script);
  }

  void _saveCode(String value) {
    if (!acceptsSettingsChanges) return;
    current = value;
    saveSetting(
      ImageProcessingPreferences.script.key,
      () => appdata.updateSettings((draft) {
        GlobalPreferenceStore(draft)
            .write(ImageProcessingPreferences.script, value);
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
    final stored = ReaderPreferenceStore(settings: appdata.settings)
        .read(preference)
        .toDouble();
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
      ).withLocalOverlay(),
    );
  }
}
