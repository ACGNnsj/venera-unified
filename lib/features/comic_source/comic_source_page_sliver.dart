part of 'comic_source_page.dart';

class _SliverComicSource extends StatefulWidget {
  const _SliverComicSource({
    super.key,
    required this.source,
    required this.manager,
    required this.edit,
    required this.update,
    required this.delete,
  });

  final ComicSource source;
  final ComicSourceManager manager;

  final void Function(ComicSource source) edit;
  final void Function(ComicSource source) update;
  final void Function(ComicSource source) delete;

  @override
  State<_SliverComicSource> createState() => _SliverComicSourceState();
}

class _SliverComicSourceState extends SettingsSaveState<_SliverComicSource> {
  JsCallbackScope? _settingsCallbacks;

  @override
  void dispose() {
    _settingsCallbacks?.dispose();
    super.dispose();
  }

  ComicSource get source => widget.source;

  bool expanded = false;

  bool _current(ComicSource target) =>
      mounted &&
      identical(source, target) &&
      !widget.manager.isClosing &&
      identical(widget.manager.find(target.key), target);

  Future<void> _saveValue(ComicSource target, String key, dynamic value) async {
    if (!_current(target) ||
        !acceptsSettingsChanges ||
        ModalRoute.of(context)?.isCurrent == false ||
        !NavigationAdmission.allows(context)) {
      return;
    }
    SourceDataEdit? edit;
    await saveSetting(
      (target, key),
      () => (edit ??= target.prepareDataEdit((draft) {
        (draft['settings'] ??= <String, dynamic>{})[key] = value;
      })).save(),
      isCurrent: () => _current(target),
    );
  }

  Future<void> _saveHidden(ComicSource target, bool value) async {
    if (!_current(target) || !acceptsSettingsChanges) return;
    SourceDataEdit? edit;
    await saveSetting(
      (target, 'hidden'),
      () => (edit ??= target.prepareDataEdit((draft) {
        if (value) {
          draft['hidden'] = true;
        } else {
          draft.remove('hidden');
        }
      })).save(),
      onSaved: SourceVisibility.instance.notifyChanged,
      isCurrent: () => _current(target),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!expanded) {
      _settingsCallbacks?.dispose();
      _settingsCallbacks = null;
    }
    final newVersion = widget.manager.isClosing
        ? null
        : widget.manager.availableUpdates[source.key];
    final hasUpdate =
        newVersion != null && compareSemVer(newVersion, source.version);
    final canManageScript = source.filePath.isNotEmpty;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(source.name, style: ts.s18),
                          Text(
                            source.version,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          if (hasUpdate)
                            Text(
                              'New Version'.tl,
                              style: TextStyle(
                                color: context.colorScheme.primary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => expanded = !expanded),
                      tooltip:
                          (expanded
                                  ? 'Hide source settings'
                                  : 'Show source settings')
                              .tl,
                      icon: Icon(
                        expanded ? Icons.expand_less : Icons.expand_more,
                      ),
                    ),
                    if (canManageScript)
                      PopupMenuButton<String>(
                        tooltip: 'Source actions'.tl,
                        onSelected: (action) {
                          switch (action) {
                            case 'origin':
                              showSourceOriginPicker(context, source);
                            case 'edit':
                              widget.edit(source);
                            case 'update':
                              widget.update(source);
                            case 'delete':
                              widget.delete(source);
                          }
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: 'origin',
                            child: Text('Manage source origin'.tl),
                          ),
                          PopupMenuItem(
                            value: 'update',
                            child: Text('Update'.tl),
                          ),
                          PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit script'.tl),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: Text('Uninstall source'.tl),
                          ),
                        ],
                      ),
                  ],
                ),
                if (canManageScript)
                  TextButton.icon(
                    onPressed: () => showSourceOriginPicker(context, source),
                    icon: const Icon(Icons.link, size: 16),
                    label: Text(
                      SourceRepositories.instance.originLabel(source.key),
                      textAlign: TextAlign.start,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (expanded) ...[
          SliverToBoxAdapter(child: settingsSaveStatus),
          SliverToBoxAdapter(
            child: protectSettings(
              Column(children: buildSourceSettings().toList()),
            ),
          ),
          SliverToBoxAdapter(
            child: protectSettings(Column(children: _buildAccount().toList())),
          ),
          SliverToBoxAdapter(
            child: ListTile(
              leading: const Icon(Icons.query_stats),
              title: Text('Diagnose readability'.tl),
              subtitle: Text(
                'Run the source script against a few samples and show which stage fails.'
                    .tl,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () {
                if (!_current(source) || widget.manager.isClosing) return;
                showSourceDiagnosisDialog(context, source: source);
              },
            ),
          ),
        ],
        const SliverToBoxAdapter(child: Divider(indent: 16, endIndent: 16)),
      ],
    );
  }

  Iterable<Widget> buildSourceSettings() sync* {
    final target = source;
    // Try to get dynamic settings first (for getters), fall back to cached settings
    _settingsCallbacks?.dispose();
    final callbacks = _settingsCallbacks = source.createSettingsCallbackScope();
    var settingsMap =
        source.getSettingsDynamic(callbacks: callbacks) ?? source.settings;

    yield SwitchListTile(
      value: target.hidden,
      title: Text('Hide from History'.tl),
      subtitle: Text(
        'Comics from this source will not appear in history or update counts'
            .tl,
      ),
      onChanged: (value) async {
        await _saveHidden(target, value);
        if (mounted) setState(() {});
      },
    );
    yield const Divider(indent: 16, endIndent: 16);
    if (settingsMap == null) {
      return;
    }
    for (var item in settingsMap.entries) {
      var key = item.key;
      String type = item.value['type'];
      try {
        if (type == "select") {
          final options = (item.value['options'] as List);
          final current =
              source.data['settings']?[key] ?? item.value['default'];
          yield Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text((item.value['title'] as String).ts(target.key)),
                const SizedBox(height: 8),
                Semantics(
                  label: (item.value['title'] as String).ts(target.key),
                  child: DropdownButtonFormField<dynamic>(
                    key: ValueKey((key, current)),
                    initialValue:
                        options.any((option) => option['value'] == current)
                        ? current
                        : null,
                    // 参照 v1.17.0 的 Select，让高度随文字撑开，避免上下内边距挤压并裁剪文字。
                    // 仅设置 itemHeight: null 不能解除按钮的紧凑高度限制，必须同时关闭 isDense。
                    isDense: false,
                    isExpanded: true,
                    itemHeight: null,
                    decoration: InputDecoration(
                      border: const OutlineInputBorder(),
                    ),
                    items: [
                      for (final option in options)
                        DropdownMenuItem<dynamic>(
                          value: option['value'],
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              (option['text'] ?? option['value']).toString().ts(
                                target.key,
                              ),
                            ),
                          ),
                        ),
                    ],
                    onChanged: acceptsSettingsChanges
                        ? (value) => unawaited(_saveValue(target, key, value))
                        : null,
                  ),
                ),
              ],
            ),
          );
        } else if (type == "switch") {
          var current = source.data['settings']?[key] ?? item.value['default'];
          yield ListTile(
            title: Text((item.value['title'] as String).ts(source.key)),
            trailing: Switch(
              value: current,
              onChanged: (v) {
                unawaited(_saveValue(target, key, v));
              },
            ),
          );
        } else if (type == "input") {
          var current =
              source.data['settings']?[key] ?? item.value['default'] ?? '';
          yield ListTile(
            title: Text((item.value['title'] as String).ts(source.key)),
            subtitle: Text(
              current,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              icon: const Icon(Icons.edit),
              tooltip: 'Edit'.tl,
              onPressed: () async {
                if (!acceptsSettingsChanges || !_current(target)) return;
                await showDialog<void>(
                  context: context,
                  animationStyle: MediaQuery.disableAnimationsOf(context)
                      ? AnimationStyle.noAnimation
                      : null,
                  barrierDismissible: false,
                  builder: (_) => _SourceSettingInput(
                    source: target,
                    settingKey: key,
                    title: (item.value['title'] as String).ts(target.key),
                    initialValue: current,
                    validator: item.value['validator'] == null
                        ? null
                        : RegExp(item.value['validator']),
                  ),
                );
                if (_current(target)) setState(() {});
              },
            ),
          );
        } else if (type == "callback") {
          yield _CallbackSetting(
            key: ValueKey(key),
            setting: item,
            source: target,
            manager: widget.manager,
          );
        } else if (type == 'tool') {
          final needsLogin =
              item.value['requiresLogin'] == true && !target.isLogged;
          yield TvFocusOutline(
            key: ValueKey(key),
            child: ListTile(
              title: Text((item.value['title'] as String).ts(target.key)),
              subtitle: needsLogin ? Text('Log in to use this tool'.tl) : null,
              trailing: const Icon(Icons.chevron_right),
              onTap: needsLogin
                  ? null
                  : () => unawaited(
                      openSourceTool(context, widget.manager, target, key),
                    ),
            ),
          );
        }
      } catch (e, s) {
        Log.error("ComicSourcePage", "Failed to build a setting\n$e\n$s");
      }
    }
  }

  Iterable<Widget> _buildAccount() sync* {
    final target = source;
    final manager = widget.manager;
    if (source.account == null) return;
    final bool logged = source.isLogged;
    if (!logged) {
      yield ListTile(
        title: Text("Log in".tl),
        trailing: const Icon(Icons.arrow_right),
        onTap: () async {
          await context.to(
            () => _LoginPage(config: source.account!, source: source),
          );
          if (_current(target)) setState(() {});
        },
      );
    }
    if (logged) {
      for (var item in source.account!.infoItems) {
        if (item.builder != null) {
          yield item.builder!(context);
        } else {
          yield ListTile(
            title: Text(item.title.tl),
            subtitle: item.data == null ? null : Text(item.data!()),
            onTap: item.onTap,
          );
        }
      }
      if (source.data["account"] is List) {
        bool loading = savingSettings;
        yield ListTile(
          title: Text("Re-login".tl),
          subtitle: Text("Click if login expired".tl),
          onTap: () async {
            if (savingSettings ||
                !acceptsSettingsChanges ||
                !_current(target)) {
              return;
            }
            final List account = target.data['account'];
            final attempt = SourceLoginAttempt.password(
              target,
              account[0],
              account[1],
            );
            await saveSetting((target, 'account'), () async {
              final result = await attempt.save();
              if (mounted && _current(target)) {
                context.showMessage(
                  message: result.error ? result.errorMessage! : 'Success'.tl,
                );
              }
            }, isCurrent: () => _current(target));
          },
          trailing: loading
              ? SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
                  ),
                )
              : const Icon(Icons.refresh),
        );
      }
      yield ListTile(
        title: Text("Log out".tl),
        onTap: () async {
          if (!_current(target) || savingSettings || !acceptsSettingsChanges) {
            return;
          }
          Future<void>? logout;
          SourceDataEdit? edit;
          await saveSetting(
            (target, 'account'),
            () async {
              edit ??= target.prepareDataEdit(
                (draft) => draft.remove('account'),
              );
              await (logout ??= Future<void>.sync(target.account!.logout));
              await edit!.save();
            },
            isCurrent: () => _current(target),
            onSaved: () {
              manager.notifyStateChange();
            },
          );
        },
        trailing: const Icon(Icons.logout),
      );
    }
  }
}
