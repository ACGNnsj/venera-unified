import 'source_failure_presentation.dart';
import 'source_tool_page.dart';

import 'package:venera_unified/components/tv_navigation.dart';

import 'source_visibility.dart';

import 'dart:async';

import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/components/window_frame.dart';
import 'package:venera_unified/components/window_selection_task.dart';
import 'package:venera_unified/foundation/navigation_admission.dart';
import 'package:venera_unified/foundation/selection_operation.dart';
import 'package:venera_unified/foundation/js_engine.dart';

import 'dart:convert';
import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/features/comic_source/comic_source_manager.dart';
import 'package:venera_unified/features/comic_source/source.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/network/cookie_jar.dart';
import 'package:venera_unified/routing/webview.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

import 'parser.dart' show compareSemVer;
import 'source_installation_widgets.dart';
import 'source_installations_scope.dart';
import 'source_translation.dart';
import 'source_repositories.dart';
import 'source_repository_page.dart';
import 'source_script_editor.dart';
import 'source_script_files.dart';
import 'source_script_session.dart';
import 'source_import_dialog.dart';
import 'source_update_service.dart';
import 'source_update_prompt.dart';
import 'source_mutation_failure.dart';
import 'diagnosis/source_diagnosis_dialog.dart';

part 'comic_source_page_settings.dart';
part 'comic_source_page_sliver.dart';
part 'comic_source_page_login.dart';

class ComicSourcePage extends StatelessWidget {
  const ComicSourcePage({
    super.key,
    this.scriptFiles = const SourceScriptFiles(),
  });

  final SourceScriptFiles scriptFiles;

  @override
  Widget build(BuildContext context) {
    final owner = SourceInstallationsScope.ownerOf(context);
    return Scaffold(
      body: _Body(
        manager: owner.queue.manager,
        updates: owner.updates,
        refresh: owner.refresh,
        scriptFiles: scriptFiles,
      ),
    );
  }
}

class _Body extends StatefulWidget {
  const _Body({
    required this.manager,
    required this.scriptFiles,
    this.updates,
    this.refresh,
  });

  final ComicSourceManager manager;
  final SourceScriptFiles scriptFiles;
  final SourceUpdateService? updates;
  final VoidCallback? refresh;

  @override
  State<_Body> createState() => _BodyState();
}

/// Reorders only enabled search slots into the configured search order;
/// disabled and non-search sources keep their installation positions.
List<ComicSource> orderedInstalledSources(List<ComicSource> installed) {
  final configured =
      GlobalPreferenceStore(appdata.settings)
          .read(DiscoveryPreferences.searchSources) ??
      const <String>[];
  if (configured.isEmpty) return List<ComicSource>.of(installed);
  final byKey = {
    for (final source in installed)
      if (source.searchPageData != null) source.key: source,
  };
  final seen = <String>{};
  final ordered = [
    for (final key in configured)
      if (seen.add(key)) ?byKey[key],
  ];
  final enabled = ordered.toSet();
  var index = 0;
  return [
    for (final source in installed)
      enabled.contains(source) ? ordered[index++] : source,
  ];
}

AppBar _sourceAppbar(BuildContext context, String title) => AppBar(
  leading: const BackButton(),
  title: Text(
    title,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
  ),
  titleTextStyle: Theme.of(context).textTheme.titleLarge
      ?.copyWith(fontSize: 20),
  toolbarHeight: (MediaQuery.textScalerOf(context).scale(20) * 1.5 + 16).clamp(
    56,
    double.infinity,
  ),
);

class _BodyState extends State<_Body> with SingleTickerProviderStateMixin {
  late final tabs = TabController(length: 2, vsync: this);
  final _openingEditors = Set<ComicSource>.identity();
  final _updates = Set<SourceUpdatePrompt>.identity();
  final _deletions = Map<ComicSource, WindowSelectionTask>.identity();
  final _deletionFailures = Map<ComicSource, SourceMutationFailure>.identity();

  void _cancelActions() {
    for (final prompt in _updates) {
      prompt.cancel();
    }
    for (final task in _deletions.values) {
      task.cancel();
    }
  }

  void updateUI() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    appdata.settings.addListener(updateUI);
    if (!widget.manager.isClosing) widget.manager.addListener(updateUI);
  }

  @override
  void didUpdateWidget(covariant _Body oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.manager, widget.manager) ||
        !identical(oldWidget.updates, widget.updates)) {
      _cancelActions();
    }
    if (!identical(oldWidget.manager, widget.manager)) {
      oldWidget.manager.removeListener(updateUI);
      if (!widget.manager.isClosing) widget.manager.addListener(updateUI);
    }
  }

  @override
  void dispose() {
    _cancelActions();
    appdata.settings.removeListener(updateUI);
    widget.manager.removeListener(updateUI);
    tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sources = widget.manager.isClosing
        ? <ComicSource>[]
        : orderedInstalledSources(widget.manager.all());
    return Column(
      children: [
        _sourceAppbar(context, 'Comic Source'.tl),
        Expanded(
          child: NestedScrollView(
            headerSliverBuilder: (context, innerScrolled) => [
              SliverToBoxAdapter(
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: FilledButton.icon(
                          onPressed: _addSource,
                          icon: const Icon(Icons.add),
                          label: Text('Add source'.tl),
                        ),
                      ),
                    ),
                    TabBar(
                      controller: tabs,
                      isScrollable: true,
                      tabAlignment: TabAlignment.start,
                      tabs: [
                        for (final title in [
                          'Installed'.tl,
                          'Source repositories'.tl,
                        ])
                          Tab(
                            height:
                                (MediaQuery.textScalerOf(context).scale(14) *
                                            1.5 +
                                        24)
                                    .clamp(48, double.infinity),
                            text: title,
                          ),
                      ],
                    ),
                    const SourceInstallationSummary(),
                  ],
                ),
              ),
            ],
            body: Builder(
              builder: (context) => TabBarView(
                controller: tabs,
                children: [
                  SmoothCustomScrollView(
                    controller: PrimaryScrollController.of(context),
                    slivers: [
                      buildCard(context),
                      if (sources.isEmpty)
                        SliverToBoxAdapter(
                          child: SourceManagementEmptyState(
                            icon: Icons.extension_outlined,
                            title: 'No installed sources'.tl,
                            description: 'Add a source link or JS/JSON file, or browse your saved repositories.'
                                .tl,
                          ),
                        ),
                      for (var source in sources)
                        _SliverComicSource(
                          key: ObjectKey(source),
                          source: source,
                          manager: widget.manager,
                          edit: edit,
                          update: update,
                          delete: delete,
                        ),
                      SliverPadding(
                        padding: EdgeInsets.only(
                          bottom: context.padding.bottom,
                        ),
                      ),
                    ],
                  ),
                  const SourceRepositoriesPanel(),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  void delete(ComicSource source) async {
    final manager = widget.manager;
    final refresh = widget.refresh;
    final path = App.dataPath;
    final task = WindowSelectionTask(context);
    bool canPresent() =>
        mounted &&
        identical(widget.manager, manager) &&
        !manager.isClosing &&
        path == App.dataPath &&
        task.canPresent;
    if (!canPresent() ||
        !identical(manager.find(source.key), source) ||
        _deletions.containsKey(source)) {
      return;
    }
    final previousFailure = _deletionFailures[source];
    if (previousFailure != null) {
      context.showMessage(message: sourceFailureMessage(previousFailure));
      return;
    }
    _deletions[source] = task;
    try {
      await task.run<void>((_) async {
        if (!canPresent()) throw const SelectionCancelled();
        final confirmed = await showSourceActionDialog(
          context: context,
          task: task,
          canPresent: canPresent,
          builder: (context, finish) => ContentDialog(
            title: 'Uninstall source'.tl,
            content: Text(
              "Delete comic source '@n' ?".tlParams({'n': source.name}),
            ).paddingHorizontal(16).paddingVertical(8),
            actions: [
              FilledButton(
                onPressed: () => finish(true),
                style: FilledButton.styleFrom(
                  backgroundColor: context.colorScheme.error,
                ),
                child: Text('Confirm'.tl),
              ),
            ],
          ),
        );
        if (confirmed != true || !canPresent()) return;
        task.checkActive();
        // Once admitted, deletion belongs to the manager even if UI closes.
        await manager.uninstallScript(
          source,
          validate: () {
            if (path != App.dataPath) {
              throw StateError(
                'Source deletion belongs to a different data directory',
              );
            }
          },
        );
        if (canPresent()) refresh?.call();
      });
    } on SelectionCancelled {
      // The original route or window no longer accepts confirmation.
    } catch (error, stack) {
      if (error is SourceMutationFailure) _deletionFailures[source] = error;
      Log.error('Uninstall comic source', error, stack);
      if (mounted && canPresent()) {
        context.showMessage(message: sourceFailureMessage(error));
      }
    } finally {
      _deletions.remove(source);
    }
  }

  void edit(ComicSource source) async {
    final task = WindowSelectionTask(context);
    final manager = widget.manager;
    if (!task.canPresent || manager.isClosing || !_openingEditors.add(source)) {
      return;
    }
    final files = widget.scriptFiles;
    final dataPath = App.dataPath;
    final cachePath = App.cachePath;
    void validatePath() {
      if (App.dataPath != dataPath) {
        throw StateError('Source editor belongs to a different data directory');
      }
    }

    void checkOrigin() {
      task.checkActive();
      validatePath();
      if (manager.isClosing || !identical(manager.find(source.key), source)) {
        throw StateError('The source is no longer available to this editor');
      }
    }

    try {
      checkOrigin();
      final session = SourceScriptSession(
        source: source,
        replace: (target, script) =>
            manager.replaceScript(target, script, validate: validatePath),
      );
      final prepared = await task
          .run<({String? draft, String? script, bool fallback})>((_) async {
            var desktopFallback = false;
            if (App.isDesktop) {
              try {
                final draft = await files.createDraft(
                  sourcePath: source.filePath,
                  cachePath: cachePath,
                );
                checkOrigin();
                await files.openEditor(draft);
                checkOrigin();
                return (draft: draft, script: null, fallback: false);
              } on SelectionCancelled {
                rethrow;
              } catch (_) {
                // Preserve the built-in fallback only for this original owner.
                checkOrigin();
                desktopFallback = true;
              }
            }
            final script = await files.read(source.filePath);
            checkOrigin();
            return (draft: null, script: script, fallback: desktopFallback);
          });
      checkOrigin();
      if (!mounted) return;
      if (prepared.draft case final draft?) {
        await showDialog<void>(
          context: context,
          animationStyle: MediaQuery.disableAnimationsOf(context)
              ? AnimationStyle.noAnimation
              : null,
          builder: (_) => SourceScriptReloadDialog(
            read: () => files.read(draft),
            onSave: session.save,
            canSave: () => session.canSave,
          ),
        );
      } else {
        if (prepared.fallback) {
          context.showMessage(
            message:
                'Could not open VS Code. Opening the built-in editor instead.'
                    .tl,
          );
        }
        await context.to(
          () => SourceScriptEditor(
            script: prepared.script!,
            onSave: session.save,
            canSave: () => session.canSave,
          ),
        );
      }
    } on SelectionCancelled {
      // Preparation still settles under its original application/window.
    } catch (error) {
      if (mounted && task.canPresent) {
        context.showMessage(message: error.toString());
      }
    } finally {
      _openingEditors.remove(source);
    }
  }

  void update(ComicSource source) async {
    final service = widget.updates;
    final manager = widget.manager;
    if (service == null) return;
    final prompt = SourceUpdatePrompt(
      context: context,
      source: source,
      manager: manager,
      service: service,
      isCurrent: () =>
          mounted &&
          identical(widget.updates, service) &&
          identical(widget.manager, manager),
    );
    _updates.add(prompt);
    try {
      await prompt.run();
    } finally {
      _updates.remove(prompt);
    }
  }

  Widget buildCard(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SourceUpdateCheckButton(
                manager: widget.manager,
                service: widget.updates,
                refresh: widget.refresh,
              ),
              IconButton(
                onPressed: help,
                tooltip: 'Help'.tl,
                icon: const Icon(Icons.help_outline),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Update checks use each source’s linked repository. Link older or manually imported sources to include them.'
                .tl,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    ),
  );

  Future<void> _addSource() => showDialog<void>(
    context: context,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    barrierDismissible: false,
    builder: (_) => const SourceImportDialog(),
  );

  void help() {
    launchUrlString(
      "https://github.com/CyrilPeng/venera-next/blob/main/doc/development/source_debugging.zh.md",
    );
  }
}
