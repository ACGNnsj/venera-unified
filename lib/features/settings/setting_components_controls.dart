part of 'setting_components.dart';

class SelectSetting extends StatelessWidget {
  const SelectSetting({
    super.key,
    required this.title,
    this.preference,
    required this.settingKey,
    required this.optionTranslation,
    this.onChanged,
    this.help,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
    this.selectorBuilder,
    this.defaultValue,
  });

  factory SelectSetting.preference({
    Key? key,
    required String title,
    required Preference<String?> preference,
    VoidCallback? onChanged,
    required Map<String, String> optionTranslation,
    String? help,
    Widget Function(BuildContext, String?, ValueChanged<String?>?)?
    selectorBuilder,
  }) => SelectSetting(
    key: key,
    title: title,
    settingKey: preference.key,
    preference: preference,
    onChanged: onChanged,
    optionTranslation: optionTranslation,
    help: help,
    selectorBuilder: selectorBuilder,
  );

  factory SelectSetting.reader({
    Key? key,
    required String title,
    required Preference<String?> preference,
    VoidCallback? onChanged,
    String? comicId,
    String? comicSource,
    bool useDeviceSettings = false,
    required Map<String, String> optionTranslation,
    String? help,
    Widget Function(BuildContext, String?, ValueChanged<String?>?)?
    selectorBuilder,
  }) => SelectSetting(
    key: key,
    title: title,
    settingKey: preference.key,
    preference: preference,
    onChanged: onChanged,
    comicId: comicId,
    comicSource: comicSource,
    useDeviceSettings: useDeviceSettings,
    optionTranslation: optionTranslation,
    help: help,
    selectorBuilder: selectorBuilder,
  );

  final Preference<String?>? preference;

  final String title;

  final String settingKey;

  final Map<String, String> optionTranslation;

  final VoidCallback? onChanged;

  final String? help;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  final Widget Function(BuildContext, String?, ValueChanged<String?>?)?
  selectorBuilder;

  /// Value shown when nothing is stored yet.
  ///
  /// The owner of the setting owns the effective default (for image
  /// translation that is [TranslationConfig.global]); without this the
  /// selector renders blank on a fresh install even though the runtime
  /// already behaves as if [defaultValue] were stored.
  final String? defaultValue;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 450) {
            return _DoubleLineSelectSettings(
              title: title,
              preference: preference,
              settingKey: settingKey,
              optionTranslation: optionTranslation,
              onChanged: onChanged,
              help: help,
              selectorBuilder: selectorBuilder,
              defaultValue: defaultValue,
              comicId: comicId,
              comicSource: comicSource,
              useDeviceSettings: useDeviceSettings,
            );
          } else {
            return _EndSelectorSelectSetting(
              title: title,
              preference: preference,
              settingKey: settingKey,
              optionTranslation: optionTranslation,
              onChanged: onChanged,
              help: help,
              selectorBuilder: selectorBuilder,
              defaultValue: defaultValue,
              comicId: comicId,
              comicSource: comicSource,
              useDeviceSettings: useDeviceSettings,
            );
          }
        },
      ),
    );
  }
}

class _DoubleLineSelectSettings extends StatefulWidget {
  const _DoubleLineSelectSettings({
    required this.title,
    this.preference,
    required this.settingKey,
    required this.optionTranslation,
    this.onChanged,
    this.help,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
    this.selectorBuilder,
    this.defaultValue,
  });

  final Preference<String?>? preference;

  final String title;

  final String settingKey;

  final Map<String, String> optionTranslation;

  final VoidCallback? onChanged;

  final String? help;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  final Widget Function(BuildContext, String?, ValueChanged<String?>?)?
  selectorBuilder;

  /// Display-only fallback for a setting that has no stored value yet.
  final String? defaultValue;

  @override
  State<_DoubleLineSelectSettings> createState() =>
      _DoubleLineSelectSettingsState();
}

class _EndSelectorSelectSetting extends StatefulWidget {
  const _EndSelectorSelectSetting({
    required this.title,
    this.preference,
    required this.settingKey,
    required this.optionTranslation,
    this.onChanged,
    this.help,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
    this.selectorBuilder,
    this.defaultValue,
  });

  final Preference<String?>? preference;

  final String title;

  final String settingKey;

  final Map<String, String> optionTranslation;

  final VoidCallback? onChanged;

  final String? help;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  final Widget Function(BuildContext, String?, ValueChanged<String?>?)?
  selectorBuilder;

  /// Display-only fallback for a setting that has no stored value yet.
  final String? defaultValue;

  @override
  State<_EndSelectorSelectSetting> createState() =>
      _EndSelectorSelectSettingState();
}

class SliderSetting extends StatefulWidget {
  const SliderSetting({
    super.key,
    required this.title,
    this.preference,
    required this.settingsIndex,
    required this.interval,
    required this.min,
    required this.max,
    this.onChanged,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
    this.valueFormatter,
  });

  factory SliderSetting.preference({
    Key? key,
    required String title,
    required NumericPreference preference,
    VoidCallback? onChanged,
    String Function(double)? valueFormatter,
  }) => SliderSetting(
    key: key,
    title: title,
    settingsIndex: preference.key,
    preference: preference,
    onChanged: onChanged,
    valueFormatter: valueFormatter,
    interval: preference.step,
    min: preference.min,
    max: preference.max,
  );

  factory SliderSetting.reader({
    Key? key,
    required String title,
    required NumericPreference preference,
    VoidCallback? onChanged,
    String? comicId,
    String? comicSource,
    bool useDeviceSettings = false,
    String Function(double)? valueFormatter,
  }) => SliderSetting(
    key: key,
    title: title,
    settingsIndex: preference.key,
    preference: preference,
    onChanged: onChanged,
    comicId: comicId,
    comicSource: comicSource,
    useDeviceSettings: useDeviceSettings,
    valueFormatter: valueFormatter,
    interval: preference.step,
    min: preference.min,
    max: preference.max,
  );

  final Preference<num>? preference;

  final String title;

  final String settingsIndex;

  final double interval;

  final double min;

  final double max;

  final VoidCallback? onChanged;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  final String Function(double value)? valueFormatter;

  @override
  State<SliderSetting> createState() => _SliderSettingState();
}

class _SliderSettingState extends _SettingState<SliderSetting, num> {
  @override
  SettingField<num> get field => SettingField.reader(
    key: widget.settingsIndex,
    preference: widget.preference,
    comicId: widget.comicId,
    sourceKey: widget.comicSource,
    useDeviceSettings: widget.useDeviceSettings,
  );
  @override
  VoidCallback? get onSaved => widget.onChanged;

  @override
  Widget build(BuildContext context) {
    final value = currentValue!.toDouble();
    return withSaveStatus(
      ListTile(
        title: SettingsHighlightedText(
          text: widget.title,
          softWrap: true,
          maxLines: 2,
        ),
        trailing: Text(
          widget.valueFormatter?.call(value) ?? value.toString(),
          style: ts.s12,
        ),
        subtitle: IgnoreBaseline(
          child: Overlay.wrap(
            alwaysSizeToContent: true,
            clipBehavior: Clip.none,
            child: Slider(
              value: value,
              onChanged: change,
              divisions: ((widget.max - widget.min) / widget.interval).toInt(),
              min: widget.min,
              max: widget.max,
            ),
          ),
        ),
      ),
    );
  }
}

class PopupWindowSetting extends StatelessWidget {
  const PopupWindowSetting({
    super.key,
    required this.title,
    required this.builder,
  });

  final Widget Function() builder;

  final String title;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: SettingsHighlightedText(text: title),
      trailing: const Icon(Icons.arrow_right),
      onTap: () {
        showPopUpWidget(appNavigation.rootContext, builder());
      },
    );
  }
}

class MultiPagesFilter extends StatefulWidget {
  const MultiPagesFilter({
    super.key,
    required this.title,
    required this.preference,
    required this.pages,
  });

  final String title;

  final Preference<List<String>?> preference;

  // key - name
  final Map<String, String> pages;

  @override
  State<MultiPagesFilter> createState() => _MultiPagesFilterState();
}

class CallbackSetting extends StatelessWidget {
  const CallbackSetting({
    super.key,
    required this.title,
    required this.callback,
    required this.actionTitle,
    this.subtitle,
  });

  final String title;

  final String? subtitle;

  final VoidCallback callback;

  final String actionTitle;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: SettingsHighlightedText(text: title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 36, maxWidth: 160),
        child: Button.normal(
          onPressed: callback,
          child: Text(
            actionTitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ),
      onTap: callback,
    );
  }
}
