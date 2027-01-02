import 'package:venera_unified/features/history/history_scope.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/components/slider_overlay.dart';
import 'package:venera_unified/features/settings/credential_setup_dialog.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/auth_storage.dart';
import 'package:venera_unified/foundation/cache_maintenance_service.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Preview while dragging; only the released choice authorizes cleanup.
class HistoryRetentionSetting extends StatefulWidget {
  const HistoryRetentionSetting({super.key});
  @override
  State<HistoryRetentionSetting> createState() =>
      _HistoryRetentionSettingState();
}

class _HistoryRetentionSettingState
    extends SettingsSaveState<HistoryRetentionSetting> {
  double? _preview;
  Object? _selection;

  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _previewDays(double value) {
    if (!acceptsSettingsChanges || savingSettings || hasSettingsSaveError) {
      return;
    }
    setState(() => _preview = value);
  }

  Future<void> _save(double value) async {
    if (!acceptsSettingsChanges || savingSettings || hasSettingsSaveError) {
      return;
    }
    final manager = HistoryScope.read(context);
    final request = manager.createRetentionChange(value.round());
    _selection = request;
    await saveSetting(
      (
        AppPreferences.historyRetentionDays.key,
        manager,
        manager.connectionGeneration,
      ),
      request.run,
      isCurrent: () => identical(_selection, request),
      onSaved: () => _preview = null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final value =
        _preview ??
        GlobalPreferenceStore(appdata.settings)
            .read(AppPreferences.historyRetentionDays)
            .toDouble();
    final enabled =
        acceptsSettingsChanges && !savingSettings && !hasSettingsSaveError;
    return protectSettings(
      Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            title: Text('Auto Clear History'.tl, softWrap: true, maxLines: 2),
            trailing: Text(
              value.toString(),
              style: const TextStyle(fontSize: 12),
            ),
            subtitle: Slider(
              value: value.clamp(0, AppPreferences.historyRetentionEditorMax),
              min: 0,
              max: AppPreferences.historyRetentionEditorMax,
              divisions:
                  (AppPreferences.historyRetentionEditorMax /
                          AppPreferences.historyRetentionEditorStep)
                      .toInt(),
              onChanged: enabled ? _previewDays : null,
              onChangeEnd: enabled ? _save : null,
            ).withLocalOverlay(),
          ),
          if (hasSettingsSaveError)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: settingsSaveStatus,
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_refresh);
    super.dispose();
  }
}

class CacheLimitSetting extends StatelessWidget {
  const CacheLimitSetting({super.key});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appdata.settings,
    builder: (context, _) => CallbackSetting(
      title: 'Cache Limit'.tl,
      subtitle:
          '${GlobalPreferenceStore(appdata.settings).read(AppPreferences.cacheSize).toInt()} MB',
      actionTitle: 'Set'.tl,
      callback: () => showDialog<void>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        builder: (_) => const _CacheLimitDialog(),
      ),
    ),
  );
}

class _CacheLimitDialog extends StatefulWidget {
  const _CacheLimitDialog();
  @override
  State<_CacheLimitDialog> createState() => _CacheLimitDialogState();
}

class _CacheLimitDialogState extends SettingsSaveState<_CacheLimitDialog> {
  late final _controller = TextEditingController(
    text: GlobalPreferenceStore(appdata.settings)
        .read(AppPreferences.cacheSize)
        .toInt()
        .toString(),
  );
  String? _error;

  void _confirm() {
    if (!acceptsSettingsChanges || savingSettings || hasSettingsSaveError) {
      return;
    }
    final text = _controller.text;
    final value = int.tryParse(text);
    if (!RegExp(r'^\d+$').hasMatch(text) ||
        value == null ||
        value > AppPreferences.maxCacheSizeMb) {
      setState(() => _error = 'Invalid input'.tl);
      return;
    }
    saveSetting(
      AppPreferences.cacheSize.key,
      () => appdata.updateSettings((draft) {
        GlobalPreferenceStore(draft).write(AppPreferences.cacheSize, value);
      }),
      onSaved: () => WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) leaveSettings();
      }),
    );
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    ContentDialog(
      title: 'Set Cache Limit'.tl,
      content: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: TextField(
          controller: _controller,
          enabled: !savingSettings && !hasSettingsSaveError,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            hintText: 'Size in MB'.tl,
            errorText: _error,
          ),
          onChanged: (_) {
            if (_error != null) setState(() => _error = null);
          },
        ),
      ),
      actions: [
        settingsSaveStatus,
        FilledButton(
          onPressed: savingSettings || hasSettingsSaveError ? null : _confirm,
          child: Text('Confirm'.tl),
        ),
      ],
    ),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

class CacheRetentionSetting extends StatelessWidget {
  const CacheRetentionSetting({super.key});

  String _label(int days) => days == 0
      ? 'Never'.tl
      : days == 1
      ? '1 day'.tl
      : '@days days'.tlParams({'days': days});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appdata.settings,
    builder: (context, _) {
      final days = normalizeCacheRetentionDays(
        GlobalPreferenceStore(appdata.settings)
            .read(AppPreferences.cacheRetentionDays),
      );
      return ListTile(
        title: Text('Keep unused cache'.tl),
        subtitle: Text(
          'Remove cached images after this many days without use.'.tl,
        ),
        trailing: DropdownButton<int>(
          value: days,
          items: [
            for (final option in allowedCacheRetentionDays)
              DropdownMenuItem(value: option, child: Text(_label(option))),
          ],
          onChanged: (value) {
            if (value == null) return;
            appdata.updateSettings((draft) {
              GlobalPreferenceStore(draft)
                  .write(AppPreferences.cacheRetentionDays, value);
            });
          },
        ),
      );
    },
  );
}

/// Whether this device can run a biometric (or device-credential) prompt.
///
/// HarmonyOS ships no `local_auth` implementation and the plugin throws
/// MissingPluginException there, so a missing plugin has to read as
/// "unsupported" instead of breaking the settings page.
Future<bool> supportsAuthorization() async {
  if (App.isOhos) return false;
  final auth = LocalAuthentication();
  try {
    return await auth.canCheckBiometrics || await auth.isDeviceSupported();
  } catch (e) {
    Log.error('Auth', 'Biometric support probe failed: $e');
    return false;
  }
}

class AuthorizationRequiredSetting extends StatefulWidget {
  const AuthorizationRequiredSetting({
    super.key,
    this.checkSupport = supportsAuthorization,
  });
  final Future<bool> Function() checkSupport;
  @override
  State<AuthorizationRequiredSetting> createState() =>
      _AuthorizationRequiredSettingState();
}

class _AuthorizationRequiredSettingState
    extends SettingsSaveState<AuthorizationRequiredSetting> {
  int _request = 0;
  bool? _preview;
  AppLockType? _lockType;
  bool _lockTypeLoaded = false;

  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(_refresh);
    _loadLockState();
  }

  Future<void> _loadLockState() async {
    final type = await AuthStorage.credentialType();
    if (mounted) {
      setState(() {
        _lockType = type;
        _lockTypeLoaded = true;
      });
    }
  }

  Future<void> _managePin() async {
    final changed = await manageAppLockCredential(context);
    if (!mounted || !changed) return;
    await _loadLockState();
    if (!mounted) return;
    context.showMessage(message: _lockTypeMessage);
  }

  String get _lockTypeMessage => switch (_lockType) {
    AppLockType.pin => 'PIN is set'.tl,
    AppLockType.password => 'Password is set'.tl,
    AppLockType.pattern => 'Pattern is set'.tl,
    _ => 'Lock removed'.tl,
  };

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(AuthorizationRequiredSetting oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.checkSupport != widget.checkSupport) {
      _request++;
      _preview = null;
    }
  }

  Future<void> _change(bool value) async {
    if (!acceptsSettingsChanges || (value && App.isOhos)) return;
    final request = ++_request;
    final checkSupport = widget.checkSupport;
    Future<bool>? checked;
    var supported = true;
    setState(() => _preview = value);
    await saveSetting(
      AppPreferences.authorizationRequired.key,
      () async {
        if (value) {
          // A retry reuses this request's completed read-only support check.
          checked ??= Future<bool>.sync(checkSupport)
              .catchError((Object error, StackTrace stack) {
                Log.error('Authorization support', error, stack);
                return false;
              });
          supported = await checked!;
        }
        if (request != _request) return;
        await appdata.updateSettings((draft) {
          if (request != _request) return;
          GlobalPreferenceStore(draft)
              .write(AppPreferences.authorizationRequired, value && supported);
        });
      },
      isCurrent: () => request == _request,
      onSaved: () {
        if (value && !supported) {
          context.showMessage(message: 'Biometrics not supported'.tl);
        }
      },
    );
    if (request == _request) _preview = null;
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final bool value =
        _preview ??
        GlobalPreferenceStore(appdata.settings)
            .read(AppPreferences.authorizationRequired);
    return protectSettings(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SwitchListTile(
            title: Text('Authorization Required'.tl),
            subtitle: App.isOhos
                ? Text(
                    'App lock is not available on HarmonyOS. An imported lock can still be turned off.'
                        .tl,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  )
                : null,
            value: value,
            onChanged: App.isOhos && !value ? null : _change,
          ),
          ListTile(
            title: Text('Unlock method'.tl),
            subtitle: Text(
              !_lockTypeLoaded
                  ? ''
                  : switch (_lockType) {
                      AppLockType.pin => 'PIN is set'.tl,
                      AppLockType.password => 'Password is set'.tl,
                      AppLockType.pattern => 'Pattern is set'.tl,
                      _ => 'No lock set'.tl,
                    },
            ),
            onTap: _managePin,
          ),
          settingsSaveStatus,
        ],
      ),
    );
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_refresh);
    super.dispose();
  }
}
