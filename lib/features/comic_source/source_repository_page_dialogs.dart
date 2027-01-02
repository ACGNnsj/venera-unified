part of 'source_repository_page.dart';

class _RepositoryActionDialog extends StatefulWidget {
  const _RepositoryActionDialog({
    required this.title,
    required this.content,
    required this.perform,
  });
  final String title;
  final String content;
  final Future<void> Function() perform;
  @override
  State<_RepositoryActionDialog> createState() =>
      _RepositoryActionDialogState();
}

class _RepositoryActionDialogState
    extends SettingsSaveState<_RepositoryActionDialog> {
  String? error;
  Future<void> submit() async {
    if (!acceptsSettingsChanges || savingSettings || hasSettingsSaveError) {
      return;
    }
    final perform = widget.perform;
    await saveSetting(
      'repository-action',
      () async {
        error = null;
        try {
          await perform();
        } on SourceFailure catch (failure) {
          error = sourceFailureMessage(failure);
        } catch (failure) {
          error = sourceFailureMessage(failure);
          rethrow;
        }
      },
      onSaved: () {
        if (error == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(leaveSettings());
          });
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.content),
          settingsSaveStatus,
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: acceptsSettingsChanges ? leaveSettings : null,
          child: Text('Cancel'.tl),
        ),
        FilledButton(
          onPressed: savingSettings || hasSettingsSaveError ? null : submit,
          child: Text(widget.title),
        ),
      ],
    ),
  );
}

Future<void> showSourceOriginPicker(
  BuildContext context,
  ComicSource source, {
  Dio Function()? createClient,
}) async {
  final repository = await showDialog<SourceRepository>(
    context: context,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => _SourceOriginPicker(source: source),
  );
  if (repository == null || !context.mounted) return;
  await showPopUpWidget(
    context,
    SourceRepositoryCatalogPage(
      repository: repository,
      sourceToLink: source,
      createClient: createClient,
    ),
  );
}

class _SourceOriginPicker extends StatefulWidget {
  const _SourceOriginPicker({required this.source});
  final ComicSource source;
  @override
  State<_SourceOriginPicker> createState() => _SourceOriginPickerState();
}

class _SourceOriginPickerState extends SettingsSaveState<_SourceOriginPicker> {
  final store = SourceRepositories.instance;
  late final origin = store.originFor(widget.source.key);
  String? error;
  bool get busy => savingSettings || hasSettingsSaveError;
  Future<void> unlink() async {
    if (!acceptsSettingsChanges || busy || origin == null) return;
    final key = widget.source.key;
    final original = origin!;
    await saveSetting(
      'origin',
      () async {
        error = null;
        try {
          await store.unlink(key, original);
        } on SourceFailure catch (failure) {
          // A different link superseded this dialog; do not remove it.
          error = sourceFailureMessage(failure);
        } catch (failure) {
          error = sourceFailureMessage(failure);
          rethrow;
        }
      },
      onSaved: () {
        if (error == null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(leaveSettings());
          });
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    SimpleDialog(
      title: Text('Manage source origin'.tl),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Text(
            'Current origin: @origin'.tlParams({
              'origin': store.originLabel(widget.source.key),
            }),
          ),
        ),
        settingsSaveStatus,
        if (error != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (origin?.kind == 'repository')
          SimpleDialogOption(
            onPressed: busy ? null : unlink,
            child: Text('Remove repository link'.tl),
          ),
        if (store.all.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Add a repository in the Repositories tab first.'.tl),
          ),
        for (final repository in store.all)
          SimpleDialogOption(
            onPressed: busy ? null : () => Navigator.pop(context, repository),
            child: ListTile(
              title: Text(repository.name),
              subtitle: Text(
                repository.url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        TextButton(
          onPressed: acceptsSettingsChanges ? leaveSettings : null,
          child: Text('Cancel'.tl),
        ),
      ],
    ),
  );
}

class SourceManagementEmptyState extends StatelessWidget {
  const SourceManagementEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
  });
  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
    child: Column(
      children: [
        Icon(
          icon,
          size: 40,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(description, textAlign: TextAlign.center),
      ],
    ),
  );
}
