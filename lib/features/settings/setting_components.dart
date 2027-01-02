import 'package:venera_unified/foundation/animation_policy.dart';

import 'dart:async';

import 'package:venera_unified/foundation/preferences.dart';

import 'setting_field.dart';
import 'settings_search_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter_reorderable_grid_view/widgets/reorderable_builder.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/pop_up_widget.dart';
import 'package:venera_unified/components/select.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

part 'setting_components_controls.dart';

const _savingIndicator = _SavingIndicator();

class _SavingIndicator extends StatelessWidget {
  const _SavingIndicator();

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(
        strokeWidth: 2,
        value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
      ),
    );
  }
}

/// Own the actual save until it finishes, including during forced unmount.
/// Each edit joins appdata's queue immediately; a later successful snapshot
/// includes earlier edits and can repair an earlier persistence failure.
abstract class _SettingState<W extends StatefulWidget, T>
    extends SettingsSaveState<W> {
  final fields = SettingFieldStore(
    readSettings: () => appdata.settings,
    updateSettings: (change) => appdata.updateSettings(change),
  );

  SettingField<T> get field;

  VoidCallback? get onSaved;

  int _revision = 0;

  T? _preview;

  SettingField<T>? _previewField;

  bool get saving => savingSettings;

  T? get currentValue =>
      _preview != null && _previewField?.matches(field) == true
      ? _preview!
      : fields.read(field);

  Future<void> change(T value) async {
    if (!acceptsSettingsChanges) return;
    final target = field;
    final revision = ++_revision;
    setState(() {
      _preview = value;
      _previewField = target;
    });
    await saveSetting(
      (
        target.key,
        target.comicId,
        target.sourceKey,
        target.scope,
        target.preference,
      ),
      () => fields.save(target, value),
      onSaved: () => onSaved?.call(),
      isCurrent: () => revision == _revision && target.matches(field),
    );
    if (revision == _revision) _preview = null;
    if (mounted) setState(() {});
  }

  Widget withSaveStatus(Widget child) => protectSettings(
    Stack(
      children: [
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            child,
            if (hasSettingsSaveError)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: settingsSaveStatus,
              ),
          ],
        ),
        if (showSettingsSaveProgress && !hasSettingsSaveError)
          const PositionedDirectional(
            top: 2,
            end: 2,
            child: IgnorePointer(child: _savingIndicator),
          ),
      ],
    ),
  );
}

class SwitchSetting extends StatefulWidget {
  const SwitchSetting({
    super.key,
    required this.title,
    this.preference,
    required this.settingKey,
    this.onChanged,
    this.subtitle,
    this.comicId,
    this.comicSource,
    this.useDeviceSettings = false,
  });

  factory SwitchSetting.preference({
    Key? key,
    required String title,
    required Preference<bool> preference,
    VoidCallback? onChanged,
    String? subtitle,
  }) => SwitchSetting(
    key: key,
    title: title,
    settingKey: preference.key,
    preference: preference,
    onChanged: onChanged,
    subtitle: subtitle,
  );

  factory SwitchSetting.reader({
    Key? key,
    required String title,
    required Preference<bool> preference,
    VoidCallback? onChanged,
    String? comicId,
    String? comicSource,
    bool useDeviceSettings = false,
    String? subtitle,
  }) => SwitchSetting(
    key: key,
    title: title,
    settingKey: preference.key,
    preference: preference,
    onChanged: onChanged,
    comicId: comicId,
    comicSource: comicSource,
    useDeviceSettings: useDeviceSettings,
    subtitle: subtitle,
  );

  final Preference<bool>? preference;

  final String title;

  final String settingKey;

  final VoidCallback? onChanged;

  final String? subtitle;

  final String? comicId;

  final String? comicSource;

  final bool useDeviceSettings;

  @override
  State<SwitchSetting> createState() => _SwitchSettingState();
}

class _SwitchSettingState extends _SettingState<SwitchSetting, bool> {
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  SettingField<bool> get field => SettingField.reader(
    key: widget.settingKey,
    preference: widget.preference,
    comicId: widget.comicId,
    sourceKey: widget.comicSource,
    useDeviceSettings: widget.useDeviceSettings,
  );

  @override
  VoidCallback? get onSaved => widget.onChanged;

  @override
  Widget build(BuildContext context) {
    final value = currentValue;
    return withSaveStatus(
      ListTile(
        title: SettingsHighlightedText(text: widget.title),
        subtitle: widget.subtitle == null ? null : Text(widget.subtitle!),
        trailing: Switch(
          key: AnimationPolicy.disabledOf(context) ? ValueKey(value) : null,
          focusNode: _focusNode,
          value: value!,
          onChanged: change,
        ),
      ),
    );
  }
}

class _DoubleLineSelectSettingsState
    extends _SettingState<_DoubleLineSelectSettings, String?> {
  @override
  SettingField<String?> get field => SettingField.reader(
    key: widget.settingKey,
    preference: widget.preference,
    comicId: widget.comicId,
    sourceKey: widget.comicSource,
    useDeviceSettings: widget.useDeviceSettings,
  );

  @override
  VoidCallback? get onSaved => widget.onChanged;

  @override
  Widget build(BuildContext context) {
    final target = field;
    final value = currentValue;
    return withSaveStatus(
      ListTile(
        title: Row(
          children: [
            Expanded(child: SettingsHighlightedText(text: widget.title)),
            const SizedBox(width: 4),
            if (widget.help != null)
              Button.icon(
                size: 18,
                icon: const Icon(Icons.help_outline),
                onPressed: () {
                  showDialog(
                    context: context,
                    animationStyle: MediaQuery.disableAnimationsOf(context)
                        ? AnimationStyle.noAnimation
                        : null,
                    builder: (context) {
                      return ContentDialog(
                        title: "Help".tl,
                        content: Text(widget.help!)
                            .paddingHorizontal(16)
                            .fixWidth(double.infinity),
                        actions: [
                          Button.filled(
                            onPressed: context.pop,
                            child: Text("OK".tl),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
          ],
        ),
        subtitle:
            widget.selectorBuilder?.call(context, value, (selected) {
              if (mounted &&
                  target.matches(field) &&
                  (selected == null ||
                      widget.optionTranslation.containsKey(selected))) {
                unawaited(change(selected));
              }
            }) ??
            Text(
              widget.optionTranslation[value] ??
                  widget.optionTranslation[widget.defaultValue] ??
                  "None",
            ),
        trailing: widget.selectorBuilder == null
            ? const Icon(Icons.arrow_drop_down)
            : null,
        onTap: widget.selectorBuilder != null
            ? null
            : () {
                var renderBox = context.findRenderObject() as RenderBox;
                var offset = renderBox.localToGlobal(Offset.zero);
                var size = renderBox.size;
                var rect = offset & size;
                final target = field;
                showMenu(
                  elevation: 3,
                  color: context.brightness == Brightness.light
                      ? const Color(0xFFF6F6F6)
                      : const Color(0xFF1E1E1E),
                  context: context,
                  position: RelativeRect.fromRect(
                    rect,
                    Offset.zero & MediaQuery.of(context).size,
                  ),
                  items: widget.optionTranslation.keys
                      .map(
                        (key) => PopupMenuItem(
                          value: key,
                          height: App.isMobile ? 46 : 40,
                          child: Text(widget.optionTranslation[key]!),
                        ),
                      )
                      .toList(),
                ).then((value) async {
                  if (value != null &&
                      mounted &&
                      target.matches(field) &&
                      widget.optionTranslation.containsKey(value)) {
                    await change(value);
                  }
                });
              },
      ),
    );
  }
}

class _EndSelectorSelectSettingState
    extends _SettingState<_EndSelectorSelectSetting, String?> {
  @override
  SettingField<String?> get field => SettingField.reader(
    key: widget.settingKey,
    preference: widget.preference,
    comicId: widget.comicId,
    sourceKey: widget.comicSource,
    useDeviceSettings: widget.useDeviceSettings,
  );

  @override
  VoidCallback? get onSaved => widget.onChanged;

  @override
  Widget build(BuildContext context) {
    final options = Map<String, String>.of(widget.optionTranslation);
    final target = field;
    final value = currentValue;
    return withSaveStatus(
      ListTile(
        title: Row(
          children: [
            Expanded(child: SettingsHighlightedText(text: widget.title)),
            const SizedBox(width: 4),
            if (widget.help != null)
              Button.icon(
                size: 18,
                icon: const Icon(Icons.help_outline),
                onPressed: () {
                  showDialog(
                    context: context,
                    animationStyle: MediaQuery.disableAnimationsOf(context)
                        ? AnimationStyle.noAnimation
                        : null,
                    builder: (context) {
                      return ContentDialog(
                        title: "Help".tl,
                        content: Text(widget.help!)
                            .paddingHorizontal(16)
                            .fixWidth(double.infinity),
                        actions: [
                          Button.filled(
                            onPressed: context.pop,
                            child: Text("OK".tl),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
          ],
        ),
        trailing:
            widget.selectorBuilder?.call(context, value, (selected) {
              if (mounted &&
                  target.matches(field) &&
                  (selected == null ||
                      widget.optionTranslation.containsKey(selected))) {
                unawaited(change(selected));
              }
            }) ??
            Select(
              current: options[value] ?? options[widget.defaultValue],
              values: options.values.toList(),
              minWidth: 64,
              onTap: (index) {
                if (mounted &&
                    target.matches(field) &&
                    index >= 0 &&
                    index < options.length) {
                  final selected = options.keys.elementAt(index);
                  if (widget.optionTranslation.containsKey(selected)) {
                    unawaited(change(selected));
                  }
                }
              },
            ),
      ),
    );
  }
}

class _MultiPagesFilterState
    extends _SettingState<MultiPagesFilter, List<String>?> {
  @override
  SettingField<List<String>?> get field =>
      SettingField(key: widget.preference.key, preference: widget.preference);

  @override
  VoidCallback? get onSaved => null;

  late List<String> keys;

  @override
  void initState() {
    keys = List<String>.from(fields.read<List<String>?>(field) ?? const []);
    keys.remove("");
    super.initState();
  }

  @override
  void dispose() {
    scrollController.dispose();
    super.dispose();
  }

  var reorderWidgetKey = UniqueKey();

  var scrollController = ScrollController();

  final _key = GlobalKey();

  @override
  Widget build(BuildContext context) {
    var tiles = keys.map((e) => buildItem(e)).toList();

    var view = ReorderableBuilder<String>(
      key: reorderWidgetKey,
      scrollController: scrollController,
      longPressDelay: App.isDesktop
          ? const Duration(milliseconds: 100)
          : const Duration(milliseconds: 500),
      dragChildBoxDecoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainer,
        boxShadow: const [
          BoxShadow(
            color: Colors.black12,
            blurRadius: 5,
            offset: Offset(0, 2),
            spreadRadius: 2,
          ),
        ],
      ),
      onReorder: (reorderFunc) {
        setState(() {
          keys = List.from(reorderFunc(keys));
        });
        updateSetting();
      },
      children: tiles,
      builder: (children) {
        return GridView(
          key: _key,
          controller: scrollController,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 1,
            mainAxisExtent: 48,
          ),
          children: children,
        );
      },
    );

    return protectSettings(
      PopUpWidgetScaffold(
        title: widget.title,
        onBack: leaveSettings,
        tailing: [
          settingsSaveStatus,
          if (keys.length < widget.pages.length)
            TextButton.icon(
              label: Text("Add".tl),
              icon: const Icon(Icons.add),
              onPressed: showAddDialog,
            ),
        ],
        body: view,
      ),
    );
  }

  Widget buildItem(String key) {
    Widget removeButton = Padding(
      padding: const EdgeInsets.only(right: 8),
      child: IconButton(
        onPressed: () {
          setState(() {
            keys.remove(key);
          });
          updateSetting();
        },
        icon: const Icon(Icons.delete_outline),
      ),
    );

    return ListTile(
      title: Text(widget.pages[key] ?? "(Invalid) $key"),
      key: Key(key),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [removeButton, const Icon(Icons.drag_handle)],
      ),
    );
  }

  void showAddDialog() {
    var canAdd = <String, String>{};
    widget.pages.forEach((key, value) {
      if (!keys.contains(key)) {
        canAdd[key] = value;
      }
    });
    var selected = <String>[];
    showDialog(
      context: context,
      animationStyle: AnimationPolicy.disabledOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return ContentDialog(
              title: "Add".tl,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: canAdd.entries
                    .map(
                      (e) => CheckboxListTile(
                        value: selected.contains(e.key),
                        title: Text(e.value),
                        key: Key(e.key),
                        onChanged: (value) {
                          setState(() {
                            if (value!) {
                              selected.add(e.key);
                            } else {
                              selected.remove(e.key);
                            }
                          });
                        },
                      ),
                    )
                    .toList(),
              ),
              actions: [
                if (selected.length < canAdd.length)
                  TextButton(
                    child: Text("Select All".tl),
                    onPressed: () {
                      setState(() {
                        selected = canAdd.keys.toList();
                      });
                    },
                  )
                else
                  TextButton(
                    child: Text("Deselect All".tl),
                    onPressed: () {
                      setState(() {
                        selected.clear();
                      });
                    },
                  ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: selected.isNotEmpty
                      ? () {
                          if (!mounted) return;
                          this.setState(() {
                            keys.addAll(selected);
                          });
                          updateSetting();
                          Navigator.pop(context);
                        }
                      : null,
                  child: Text("Add".tl),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void updateSetting() {
    unawaited(change(List<String>.of(keys)));
  }
}

class SettingPartTitle extends StatelessWidget {
  const SettingPartTitle({super.key, required this.title, required this.icon});

  final String title;

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: context.colorScheme.onSurface.withValues(alpha: 0.1),
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(icon, size: 24),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: ts.s18)),
          ],
        ),
      ),
    );
  }
}
