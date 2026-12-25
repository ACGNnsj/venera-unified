part of 'source_transaction_journal.dart';

extension _SourceTransactionJournalRecovery on SourceTransactionJournal {
  Future<void> _recoverEntry(
    Map<String, dynamic> entry, {
    required bool forward,
  }) async {
    final relative = entry['path'] as String;
    final kind = entry['kind'] as String;
    final before = SourceTransactionJournal._decode(entry['before']);
    final afters = (entry['after'] as List)
        .map(SourceTransactionJournal._decode)
        .toList();
    final current = _read(relative);
    final desired = forward && kind != 'temporary' ? afters.last : before;
    if (SourceTransactionJournal._sameBytes(current, desired)) return;
    if (kind == 'script' || kind == 'data') {
      if (!SourceTransactionJournal._sameBytes(current, before) &&
          !afters.any(
            (value) => SourceTransactionJournal._sameBytes(current, value),
          )) {
        throw FileSystemException(
          'Source transaction preserves later file contents',
          p.join(root, relative),
        );
      }
      await _replace(relative, desired, expected: current);
      return;
    }
    if (kind == 'temporary') {
      if (current != null &&
          !afters.any(
            (value) => SourceTransactionJournal._prefix(current, value),
          )) {
        throw FileSystemException(
          'Source settings staging contains unknown contents',
          relative,
        );
      }
      await _replace(relative, before, expected: current);
      return;
    }
    if (!forward &&
        afters.any(
          (value) => SourceTransactionJournal._sameBytes(current, value),
        )) {
      await _replace(relative, before, expected: current);
      return;
    }
    if (current == null ||
        (forward && SourceTransactionJournal._sameBytes(current, before))) {
      await _replace(relative, desired, expected: current);
      return;
    }
    if (kind == 'backup' &&
        afters.any(
          (value) => SourceTransactionJournal._prefix(current, value),
        )) {
      await _replace(relative, desired, expected: current);
      return;
    }
    if ((entry['delta'] as Map)['exactOnly'] == true) {
      throw FileSystemException(
        'Source transaction cannot merge invalid prior settings',
        relative,
      );
    }
    Map<String, dynamic> document;
    try {
      document = jsonDecode(utf8.decode(current)) as Map<String, dynamic>;
      if (document['settings'] is! Map) {
        throw const FormatException('Missing settings');
      }
    } catch (_) {
      if (kind == 'backup' &&
          afters.any(
            (value) => SourceTransactionJournal._prefix(current, value),
          )) {
        await _replace(relative, desired, expected: current);
        return;
      }
      throw FileSystemException(
        'Source transaction preserves unknown settings contents',
        relative,
      );
    }
    final original = jsonEncode(document);
    final conflicts = SourceTransactionJournal.applySettingsDelta(
      document['settings'] as Map<String, dynamic>,
      entry['delta'] as Map<String, dynamic>,
      forward: forward,
    );
    if (jsonEncode(document) != original) {
      await _replace(
        relative,
        utf8.encode(jsonEncode(document)),
        expected: current,
      );
    }
    if (conflicts.isNotEmpty) {
      throw StateError(
        'Source transaction preserves newer settings: ${conflicts.join(', ')}',
      );
    }
  }

  Future<void> _replace(
    String relative,
    List<int>? contents, {
    required List<int>? expected,
  }) async {
    final target = File(p.join(root, relative));
    _checkTarget(
      relative,
      _entries.singleWhere((e) => e['path'] == relative)['kind'] as String,
    );
    if (contents == null) {
      if (target.existsSync()) await target.delete();
      return;
    }
    final name = 'work-${const Uuid().v4()}';
    _owned[name] = SourceTransactionJournal._encode(contents);
    _save();
    SourceDataJournal.checkPath(
      root,
      directory.path,
      FileSystemEntityType.directory,
    );
    await directory.create();
    final temporary = File(p.join(directory.path, name));
    SourceDataJournal.checkPath(
      root,
      temporary.path,
      FileSystemEntityType.file,
    );
    if (temporary.existsSync()) {
      throw FileSystemException(
        'Source recovery staging already exists',
        temporary.path,
      );
    }
    await temporary.writeAsBytes(contents, flush: true);
    await _event('recovery-written:$relative');
    await target.parent.create(recursive: true);
    _checkActive();
    _checkTarget(
      relative,
      _entries.singleWhere((e) => e['path'] == relative)['kind'] as String,
    );
    if (!SourceTransactionJournal._sameBytes(_read(relative), expected)) {
      throw FileSystemException(
        'Source recovery target changed before replacement',
        target.path,
      );
    }
    await temporary.rename(target.path);
  }

  Future<void> _validateOwned() async {
    SourceDataJournal.checkPath(
      root,
      directory.path,
      FileSystemEntityType.directory,
    );
    for (final entry in _owned.entries) {
      final file = File(p.join(directory.path, entry.key));
      SourceDataJournal.checkPath(root, file.path, FileSystemEntityType.file);
      if (file.existsSync() &&
          !SourceTransactionJournal._prefix(
            await file.readAsBytes(),
            SourceTransactionJournal._decode(entry.value),
          )) {
        throw FileSystemException(
          'Source transaction staging was changed',
          file.path,
        );
      }
    }
  }

  List<int>? _read(String relative) {
    final target = File(p.join(root, relative));
    SourceDataJournal.checkPath(root, target.path, FileSystemEntityType.file);
    return target.existsSync() ? target.readAsBytesSync() : null;
  }

  void _checkTarget(
    String relative,
    String kind, {
    bool checkFilesystem = true,
  }) {
    final source = p.dirname(relative) == 'comic_source';
    final name = p.basename(relative);
    final valid = switch (kind) {
      'script' => source && name.endsWith('.js'),
      'data' =>
        source &&
            name.endsWith('.data') &&
            SourceTransactionJournal._keys.hasMatch(
              name.substring(0, name.length - 5),
            ),
      'settings' || 'backup' || 'temporary' => [
        'appdata.json',
        'syncdata.json',
        'appdata.json.bak',
        'syncdata.json.bak',
        'appdata.json.tmp',
        'syncdata.json.tmp',
      ].contains(relative),
      _ => false,
    };
    if (!valid || p.isAbsolute(relative)) {
      throw const FormatException('Invalid source transaction target');
    }
    if (checkFilesystem) {
      SourceDataJournal.checkPath(
        root,
        p.join(root, relative),
        FileSystemEntityType.file,
      );
    }
  }

  void _validate(Object? id) {
    if (_intent!['version'] != 1 ||
        _intent!['root'] != root ||
        id is! String ||
        !SourceTransactionJournal._ids.hasMatch(id) ||
        _intent!['id'] != id ||
        ![
          'preparing',
          'applying',
          'rollback',
          'committed',
        ].contains(_intent!['phase'])) {
      throw const FormatException('Invalid source transaction identity');
    }
    final paths = <String>{};
    for (final entry in _entries) {
      _checkTarget(
        entry['path'] as String,
        entry['kind'] as String,
        checkFilesystem: false,
      );
      if (!paths.add(entry['path'] as String) ||
          (entry['after'] as List).isEmpty) {
        throw const FormatException('Invalid source transaction resource list');
      }
      SourceTransactionJournal._decode(entry['before']);
      (entry['after'] as List).forEach(SourceTransactionJournal._decode);
      if (['settings', 'backup', 'temporary'].contains(entry['kind'])) {
        _checkDelta(entry['delta'] as Map<String, dynamic>);
      }
      if (entry['kind'] == 'data' &&
          entry['path'] != p.join('comic_source', '${_intent!['key']}.data')) {
        throw const FormatException('Source data identity mismatch');
      }
    }
    if (_entries.where((e) => e['kind'] == 'script').length != 1) {
      throw const FormatException('Missing source transaction script');
    }
    for (final entry in _owned.entries) {
      if (!['original.js', 'manifest.json'].contains(entry.key) &&
          !(entry.key.startsWith('work-') &&
              SourceTransactionJournal._ids.hasMatch(entry.key.substring(5)))) {
        throw const FormatException('Invalid source transaction staging name');
      }
      if (SourceTransactionJournal._decode(entry.value) == null) {
        throw const FormatException('Missing staging contents');
      }
    }
  }
}
