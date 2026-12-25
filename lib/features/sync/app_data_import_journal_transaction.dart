part of 'app_data_import_journal.dart';

class AppDataImportTransaction {
  AppDataImportTransaction._(this._journal, this.id);
  final AppDataImportJournal _journal;
  final String id;

  String get directoryPath =>
      p.join(_journal.dataPath, '.app-data-import-${_id(id)}');
  Row get _row =>
      _journal._operation(id) ??
      (throw StateError('Import transaction has been acknowledged'));
  String? get syncOperationId => _row['sync_id'] as String?;
  int? get committedAt => _row['committed_at'] as int?;
  DataSyncCommitState get state => switch (_phase(_row)) {
    'applied' => DataSyncCommitState.applied,
    'preparing' || 'prepared' || 'rolledBack' => DataSyncCommitState.notApplied,
    _ => DataSyncCommitState.recoveryRequired,
  };

  Set<String> get unrestoredResources {
    final names = {
      for (final row in _journal._resources(id))
        if (row['phase'] != 'prepared' && row['phase'] != 'restored')
          row['name'] as String,
    };
    for (final database in _databases) {
      if (_sidecars.any((suffix) => names.contains(database + suffix))) {
        names.add(database);
      }
    }
    return names;
  }

  Future<void> _event(String phase, [String? resource]) async {
    await _journal._observer?.call(AppDataImportEvent(phase, id, resource));
  }

  String _backup(String name) => _owned('before', name);
  String _owned(String folder, String name) {
    _checkName(name);
    final result = p.join(directoryPath, folder, name);
    _checkPath(_journal.dataPath, result);
    return result;
  }

  List<Row> _group(String resource) {
    _checkName(resource);
    final names = {
      resource,
      if (_databases.contains(resource))
        for (final suffix in _sidecars) resource + suffix,
      if (_metadata.contains(resource)) ...['$resource.bak', '$resource.tmp'],
    };
    final rows = _journal
        ._resources(id)
        .where((row) => names.contains(row['name']))
        .toList();
    if (!rows.any((row) => row['name'] == resource)) {
      throw StateError('Resource was not prepared: $resource');
    }
    return rows;
  }

  Future<void> _verifyBackup(Row row) async {
    if (row['existed'] == 0) return;
    final hash = row['before_hash'];
    final path = _backup(row['name'] as String);
    if (hash is! String || await _fingerprint(path) != hash) {
      throw FileSystemException('Import backup is missing or damaged', path);
    }
  }

  Future<void> markChanging(String resource) async {
    final phase = _phase(_row);
    if (!const {'prepared', 'applying'}.contains(phase)) {
      throw StateError('Import is not accepting changes');
    }
    final rows = _group(resource);
    for (final row in rows.where((row) => row['phase'] == 'prepared')) {
      await _verifyBackup(row);
      final target = _journal._target(row['name'] as String);
      if (row['existed'] == 0
          ? _type(target) != FileSystemEntityType.notFound
          : await _fingerprint(target) != row['before_hash']) {
        throw FileSystemException(
          'Import resource changed after preparation',
          target,
        );
      }
    }
    runSqliteTransaction(_journal._db, () {
      _journal._db.execute(
        "UPDATE import_operations SET phase='applying' WHERE id=?",
        [id],
      );
      for (final row in rows) {
        if (row['phase'] == 'prepared') {
          _journal._db.execute(
            "UPDATE import_resources SET phase='changing' WHERE operation_id=? AND name=?",
            [id, row['name']],
          );
        }
      }
    });
    await _event('changing', resource);
  }

  Future<void> replaceFile(String resource, File source) =>
      _replace(resource, source.path, 'file');

  Future<void> replaceDirectory(String resource, Directory source) =>
      _replace(resource, source.path, 'directory');

  Future<void> _replace(String resource, String source, String kind) async {
    final row = _group(resource).firstWhere((row) => row['name'] == resource);
    if (row['kind'] != kind) throw ArgumentError('Resource type mismatch');
    final staged = _owned('staged', resource);
    if (_type(staged) != FileSystemEntityType.notFound) {
      throw FileSystemException('Import staging is already occupied', staged);
    }
    await _copy(source, staged);
    await markChanging(resource);
    final target = _journal._target(resource);
    if (_databases.contains(resource)) {
      for (final suffix in _sidecars) {
        await _retire(_journal._target(resource + suffix));
      }
    }
    await _retire(target);
    await _event('targetRemoved', resource);
    _rename(staged, target);
    _journal._db.execute(
      "UPDATE import_resources SET phase='installed' WHERE operation_id=? AND name=?",
      [id, resource],
    );
    await _event('replaced', resource);
  }

  Future<void> _retire(String target) async {
    _checkPath(_journal.dataPath, target);
    if (_type(target) == FileSystemEntityType.notFound) return;
    _checkTree(target);
    final discarded = p.join(
      directoryPath,
      'discarded',
      '${p.basename(target)}-${const Uuid().v4()}',
    );
    _checkPath(_journal.dataPath, discarded);
    _rename(target, discarded);
  }

  /// Copies from immutable backups on every attempt until markRolledBack.
  /// A failed DB group leaves its base in unrestoredResources.
  Future<List<DataSyncDiagnostic>> restore({
    Set<String> skip = const {},
  }) async {
    if (!const {'prepared', 'applying', 'rollingBack'}.contains(_phase(_row))) {
      throw StateError('Cannot restore a terminal import');
    }
    for (final name in skip) {
      _checkName(name);
    }
    final rows = _journal
        ._resources(id)
        .where((row) => row['phase'] != 'prepared')
        .toList();
    final skipped = {
      ...skip,
      for (final name in skip)
        if (_databases.contains(name))
          for (final suffix in _sidecars) name + suffix,
    };
    runSqliteTransaction(_journal._db, () {
      _journal._db.execute(
        "UPDATE import_operations SET phase='rollingBack' WHERE id=?",
        [id],
      );
      for (final row in rows) {
        _journal._db.execute(
          "UPDATE import_resources SET phase='restoring' WHERE operation_id=? AND name=?",
          [id, row['name']],
        );
      }
    });
    final groups = <List<Row>>[];
    for (final database in _databases) {
      final group = rows
          .where(
            (row) =>
                row['name'] == database ||
                _sidecars.any((suffix) => row['name'] == database + suffix),
          )
          .toList();
      if (group.isNotEmpty) groups.add(group);
    }
    groups.addAll(
      rows
          .where(
            (row) => !_databases.any(
              (database) =>
                  row['name'] == database ||
                  _sidecars.any((suffix) => row['name'] == database + suffix),
            ),
          )
          .map((row) => [row]),
    );
    final failures = <DataSyncDiagnostic>[];
    for (final group in groups) {
      if (group.any((row) => skipped.contains(row['name']))) continue;
      final name = group.first['name'] as String;
      try {
        for (final row in group) {
          await _verifyBackup(row);
        }
        // Old sidecars cannot be installed against the new main file. First
        // isolate all sidecars from this uncommitted database epoch.
        for (final row in group.where(
          (row) => _databases.any(
            (database) =>
                _sidecars.any((suffix) => row['name'] == database + suffix),
          ),
        )) {
          await _retire(_journal._target(row['name'] as String));
        }
        group.sort((a, b) {
          final aMain = _databases.contains(a['name']);
          final bMain = _databases.contains(b['name']);
          return aMain == bMain ? 0 : (aMain ? -1 : 1);
        });
        for (final row in group) {
          await _restoreOne(row);
        }
      } catch (error, stack) {
        // A sibling may have restored successfully. The entire DB group still
        // cannot be reopened while its remaining sidecars are unresolved.
        for (final row in group) {
          _journal._db.execute(
            "UPDATE import_resources SET phase='restoring' WHERE operation_id=? AND name=?",
            [id, row['name']],
          );
        }
        failures.add((stage: 'restore $name', error: error, stack: stack));
      }
    }
    return failures;
  }

  Future<void> _restoreOne(Row row) async {
    final resource = row['name'] as String;
    await _event('restoring', resource);
    final target = _journal._target(resource);
    final staged = _owned('staged', resource);
    await _deleteOwned(directoryPath, staged);
    if (row['existed'] == 1) {
      await _copy(_backup(resource), staged);
      if (await _fingerprint(staged) != row['before_hash']) {
        throw FileSystemException(
          'Restored import copy failed verification',
          staged,
        );
      }
    }
    await _retire(target);
    if (row['existed'] == 1) _rename(staged, target);
    _journal._db.execute(
      "UPDATE import_resources SET phase='restored' WHERE operation_id=? AND name=?",
      [id, resource],
    );
    await _event('restored', resource);
  }

  Future<void> markRolledBack() async {
    if (!const {
      'prepared',
      'rollingBack',
      'rolledBack',
    }.contains(_phase(_row))) {
      throw StateError('Import has not been restored');
    }
    if (unrestoredResources.isNotEmpty) {
      throw StateError('Import still has unrestored resources');
    }
    _journal._db.execute(
      "UPDATE import_operations SET phase='rolledBack' WHERE id=?",
      [id],
    );
    await _event('rolledBack');
  }

  Future<void> markApplied(int timestamp) async {
    if (!isValidDataSyncCommitTime(timestamp)) {
      throw ArgumentError.value(
        timestamp,
        'timestamp',
        'Invalid import commit time',
      );
    }
    final phase = _phase(_row);
    if (phase == 'applied') {
      if (committedAt != timestamp) {
        throw StateError('Import time is immutable');
      }
      return;
    }
    if (!const {'prepared', 'applying'}.contains(phase)) {
      throw StateError('Import cannot commit after rollback');
    }
    _journal._resources(id);
    await _event('beforeApplied');
    _journal._db.execute(
      "UPDATE import_operations SET phase='applied', committed_at=? WHERE id=?",
      [timestamp, id],
    );
    await _event('applied');
  }

  Future<void> cleanup() => _journal.cleanup(id);
}
