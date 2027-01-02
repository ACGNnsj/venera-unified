part of 'image_translation.dart';

/// Glossary editor for one comic, grouped under its 'cid@sourceKey' key.
class _GlossaryCard extends StatefulWidget {
  const _GlossaryCard({required this.comicKey});

  final String comicKey;

  @override
  State<_GlossaryCard> createState() => _GlossaryCardState();
}

class _GlossaryCardState extends State<_GlossaryCard> {
  final _source = TextEditingController();
  final _translation = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _source.dispose();
    _translation.dispose();
    super.dispose();
  }

  /// Imports a glossary file, or another comic's table, after showing what it
  /// would change. Nothing is written until the preview is confirmed.
  Future<void> _import(String cid, String sourceKey) async {
    GlossaryFileData data;
    FileSelection? file;
    try {
      file = await selectFile(ext: GlossaryFile.extensions);
      if (file == null) return;
      final extension = file.name.split('.').last;
      data = GlossaryFile.decode(await file.readAsBytes(), extension);
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message.tl);
      return;
    } finally {
      await file?.dispose();
    }
    if (!mounted) return;
    final choice = await showDialog<({bool replace, bool preferImported})>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => _GlossaryImportDialog(
        current: ImageTranslationService.instance.glossaryOf(cid, sourceKey),
        file: data,
      ),
    );
    if (choice == null || !mounted) return;
    final changed = ImageTranslationService.instance.importGlossary(
      cid,
      sourceKey,
      data.terms,
      replace: choice.replace,
      preferImported: choice.preferImported,
    );
    if (!mounted) return;
    setState(() {
      _error = changed == 0 ? 'No new terms'.tl : null;
    });
    context.showMessage(
      message: 'Imported @count terms'.tlParams({'count': changed}),
    );
  }

  Future<void> _export(String cid, String sourceKey) async {
    final service = ImageTranslationService.instance;
    final entries = service.glossaryOf(cid, sourceKey);
    if (entries.isEmpty) {
      setState(() => _error = 'No terms to export'.tl);
      return;
    }
    final config = TranslationConfig.of(cid, sourceKey);
    final text = GlossaryFile.encode(
      entries,
      'json',
      sourceLang: config.sourceLang,
      targetLang: config.targetLang,
    );
    final name = widget.comicKey.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    await saveFileForWindow(
      context,
      data: utf8.encode(text),
      filename: 'glossary-$name.json',
    );
  }

  void _add(String cid, String sourceKey) {
    final ok = ImageTranslationService.instance.setGlossaryEntry(
      cid,
      sourceKey,
      _source.text,
      _translation.text,
    );
    setState(() {
      _error = ok ? null : 'Invalid term'.tl;
      if (ok) {
        _source.clear();
        _translation.clear();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final service = ImageTranslationService.instance;
    final (cid, sourceKey) = _splitComicKey(widget.comicKey);
    final entries = service.glossaryOf(cid, sourceKey);
    final blocked = service.blockedTermsOf(cid, sourceKey);
    final errorColor = Theme.of(context).colorScheme.error;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: ExpansionTile(
        title: Text(widget.comicKey),
        subtitle: Text(entries.length.toString() + ' terms'.tl),
        children: [
          for (final entry in entries.entries)
            ListTile(
              dense: true,
              title: Text('${entry.key} → ${entry.value}'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: const Icon(Icons.block),
                    tooltip: 'Delete & block'.tl,
                    onPressed: () => service.removeGlossaryEntry(
                      cid,
                      sourceKey,
                      entry.key,
                      block: true,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete),
                    tooltip: 'Delete'.tl,
                    onPressed: () =>
                        service.removeGlossaryEntry(cid, sourceKey, entry.key),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _source,
                    decoration: InputDecoration(hintText: 'Source term'.tl),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _translation,
                    decoration: InputDecoration(hintText: 'Translation'.tl),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.add),
                  tooltip: 'Add'.tl,
                  onPressed: () => _add(cid, sourceKey),
                ),
              ],
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_error!, style: TextStyle(color: errorColor)),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Row(
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.file_open),
                  label: Text('Import'.tl),
                  onPressed: () => _import(cid, sourceKey),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.save_alt),
                  label: Text('Export'.tl),
                  onPressed: () => _export(cid, sourceKey),
                ),
              ],
            ),
          ),
          if (blocked.isNotEmpty)
            ListTile(dense: true, title: Text('Blocked terms'.tl)),
          for (final term in blocked)
            ListTile(
              dense: true,
              title: Text(term),
              trailing: TextButton(
                onPressed: () => service.unblockTerm(cid, sourceKey, term),
                child: Text('Unblock'.tl),
              ),
            ),
        ],
      ),
    );
  }
}

/// Preview of a glossary import: what is added, what conflicts, and whether
/// the file replaces the comic's terms or merges into them.
class _GlossaryImportDialog extends StatefulWidget {
  const _GlossaryImportDialog({required this.current, required this.file});

  final Map<String, String> current;
  final GlossaryFileData file;

  @override
  State<_GlossaryImportDialog> createState() => _GlossaryImportDialogState();
}

class _GlossaryImportDialogState extends State<_GlossaryImportDialog> {
  bool _replace = false;
  bool _preferImported = false;

  @override
  Widget build(BuildContext context) {
    final incoming = widget.file.terms;
    final current = widget.current;
    final added = incoming.keys
        .where((key) => !current.containsKey(key))
        .length;
    final conflicts = incoming.entries
        .where(
          (entry) =>
              current.containsKey(entry.key) &&
              current[entry.key] != entry.value,
        )
        .toList();
    final removed = _replace
        ? current.keys.where((key) => !incoming.containsKey(key)).length
        : 0;
    final errorColor = Theme.of(context).colorScheme.error;
    return ContentDialog(
      title: 'Import glossary'.tl,
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '@count terms in the file'.tlParams({'count': incoming.length}),
            ),
            if (added > 0) Text('@count new'.tlParams({'count': added})),
            if (conflicts.isNotEmpty)
              Text(
                '@count conflicts'.tlParams({'count': conflicts.length}),
                style: TextStyle(color: errorColor),
              ),
            if (widget.file.invalidEntries.isNotEmpty)
              Text(
                '@count rejected'.tlParams({
                  'count': widget.file.invalidEntries.length,
                }),
              ),
            if (removed > 0)
              Text('@count removed'.tlParams({'count': removed})),
            if (conflicts.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final entry in conflicts.take(5))
                Text(
                  '${entry.key}: ${current[entry.key]} → ${entry.value}',
                  style: const TextStyle(fontSize: 12),
                ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: _preferImported,
                title: Text('Use the file translation on conflicts'.tl),
                onChanged: (value) =>
                    setState(() => _preferImported = value ?? false),
              ),
            ],
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _replace,
              title: Text('Replace existing terms'.tl),
              onChanged: (value) => setState(() => _replace = value ?? false),
            ),
          ],
        ),
      ),
      actions: [
        Button.filled(onPressed: context.pop, child: Text('Cancel'.tl)),
        Button.filled(
          onPressed: () =>
              Navigator.of(context)
                  .pop((replace: _replace, preferImported: _preferImported)),
          child: Text('Import'.tl),
        ),
      ],
    );
  }
}

/// One downloadable translation component (detector / OCR model).
class _ModelTile extends StatelessWidget {
  const _ModelTile({required this.component, required this.required});

  final ModelComponent component;
  final bool required;

  String _subtitle(ModelDownloadState state, bool installed) {
    final parts = <String>[
      _formatBytes(component.approxSizeBytes),
      installed ? 'Installed'.tl : 'Not installed'.tl,
    ];
    if (required) parts.insert(0, 'Required'.tl);
    if (state.downloading) {
      parts.add('${(state.progress * 100).toStringAsFixed(0)}%');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final store = TranslationModelStore.instance;
    final state = store.stateOf(component);
    final installed = component.isInstalled;
    final errorColor = Theme.of(context).colorScheme.error;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          key: ValueKey('model-${component.id}'),
          title: Text(component.id),
          subtitle: Text(_subtitle(state, installed)),
          trailing: state.downloading
              ? IconButton(
                  icon: const Icon(Icons.cancel),
                  tooltip: 'Cancel'.tl,
                  onPressed: () => store.cancelDownload(component),
                )
              : installed
              ? IconButton(
                  icon: const Icon(Icons.delete),
                  tooltip: 'Delete'.tl,
                  onPressed: () => store.delete(component),
                )
              : IconButton(
                  icon: const Icon(Icons.download),
                  tooltip: 'Download'.tl,
                  onPressed: () => store.download(component),
                ),
        ),
        if (state.downloading)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: LinearProgressIndicator(value: state.progress),
          ),
        if (state.error != null && !state.downloading)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(state.error!, style: TextStyle(color: errorColor)),
            ),
          ),
      ],
    );
  }
}
