import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';
import 'package:venera_unified/foundation/sqlite_connection.dart';
import 'package:venera_unified/foundation/sqlite_transaction.dart';

import 'data_sync_commit.dart';

part 'app_data_import_journal_transaction.dart';
part 'app_data_import_journal_path_utils.dart';

typedef AppDataImportObserver =
    FutureOr<void> Function(AppDataImportEvent event);

class AppDataImportEvent {
  const AppDataImportEvent(this.phase, this.id, [this.resource]);
  final String phase;
  final String id;
  final String? resource;
}

class AppDataImportReceipt {
  const AppDataImportReceipt({
    required this.id,
    required this.syncOperationId,
    required this.commitState,
    required this.committedAt,
  });
  final String id;
  final String? syncOperationId;
  final DataSyncCommitState commitState;
  final int? committedAt;
}

const _databases = {'history.db', 'local_favorite.db', 'cookie.db'};
const _metadata = {'appdata.json', 'syncdata.json'};
const _sidecars = ['-journal', '-wal', '-shm'];

/// Resources that are directories rather than files.
const _directories = {'comic_source', 'collection_covers'};
final _allowed = {
  ..._directories,
  ..._databases,
  for (final name in _databases)
    for (final suffix in _sidecars) name + suffix,
  for (final name in _metadata) ...[name, '$name.bak', '$name.tmp'],
};

/// An import's disk protocol, independent of Flutter and open application stores.
/// The caller must exclude writers and close affected databases before prepare.
class AppDataImportJournal {
  AppDataImportJournal._(this.dataPath, this._db, this._observer);

  factory AppDataImportJournal.open(
    String dataPath, {
    AppDataImportObserver? observer,
  }) {
    final root = Directory(p.normalize(p.absolute(dataPath)));
    root.createSync(recursive: true);
    final resolved = p.normalize(root.resolveSymbolicLinksSync());
    final journalPath = p.join(resolved, '.app-data-import.sqlite');
    for (final suffix in ['', ..._sidecars]) {
      _checkPath(resolved, journalPath + suffix);
    }
    final db = openSqliteDatabase(journalPath);
    try {
      // This journal coordinates files outside SQLite; do not weaken its
      // durable intent/terminal records to the application store defaults.
      db.execute('PRAGMA synchronous = FULL;');
      db.execute('PRAGMA foreign_keys = ON;');
      final version = db.select('PRAGMA user_version;').single.values.first;
      if (version != 0 && version != 1) {
        throw const FormatException('Unsupported app-data import journal');
      }
      runSqliteTransaction(db, () {
        db.execute('''
          CREATE TABLE IF NOT EXISTS import_operations (
            id TEXT PRIMARY KEY,
            sync_id TEXT,
            phase TEXT NOT NULL,
            committed_at INTEGER,
            resource_manifest TEXT,
            cleaned INTEGER NOT NULL DEFAULT 0
          );
          CREATE TABLE IF NOT EXISTS import_resources (
            operation_id TEXT NOT NULL REFERENCES import_operations(id) ON DELETE CASCADE,
            name TEXT NOT NULL,
            kind TEXT NOT NULL,
            existed INTEGER NOT NULL,
            before_hash TEXT,
            phase TEXT NOT NULL,
            PRIMARY KEY (operation_id, name)
          );
          PRAGMA user_version = 1;
        ''');
      });
      return AppDataImportJournal._(resolved, db, observer);
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  final String dataPath;
  final Database _db;
  final AppDataImportObserver? _observer;
  bool _closed = false;

  void _checkOpen() {
    if (_closed) throw StateError('Import journal is closed');
  }

  List<AppDataImportReceipt> get receipts {
    _checkOpen();
    return [
      for (final row in _db.select(
        "SELECT * FROM import_operations WHERE phase IN ('applied', 'rolledBack') ORDER BY rowid",
      ))
        _receipt(row),
    ];
  }

  /// Include unfinished intents: absence of a terminal receipt alone cannot
  /// establish that a sync download never reached the replacement boundary.
  bool containsSyncOperation(String syncOperationId) {
    _checkOpen();
    var found = false;
    for (final row in _db.select('SELECT * FROM import_operations')) {
      _id(row['id']);
      _phase(row);
      final syncId = row['sync_id'];
      if (syncId != null && (syncId is! String || syncId.isEmpty)) {
        throw const FormatException('Invalid import sync identity');
      }
      if (syncId == syncOperationId) {
        if (found) {
          throw const FormatException('Duplicate import sync identity');
        }
        found = true;
      }
    }
    return found;
  }

  /// Check before saving settings or closing application stores. Recovery may
  /// need the current files unchanged and must run before any store is opened.
  void checkReadyForImport() {
    _checkOpen();
    String? recoveryPath;
    try {
      for (final row in _db.select(
        'SELECT * FROM import_operations ORDER BY rowid',
      )) {
        recoveryPath = null;
        final id = _id(row['id']);
        recoveryPath = p.join(dataPath, '.app-data-import-$id');
        if (!const {'applied', 'rolledBack'}.contains(_phase(row))) {
          throw StateError('An earlier import must be recovered first');
        }
      }
    } catch (error, stack) {
      throw DataSyncImportFailure(
        commitState: DataSyncCommitState.recoveryRequired,
        recoveryPath: recoveryPath,
        failures: [
          (stage: 'pending import recovery', error: error, stack: stack),
        ],
      );
    }
  }

  Future<AppDataImportTransaction> prepare({
    required Set<String> resources,
    String? syncOperationId,
  }) async {
    checkReadyForImport();
    if (syncOperationId != null && syncOperationId.trim().isEmpty) {
      throw ArgumentError.value(syncOperationId, 'syncOperationId');
    }
    final names = <String>{
      ...resources,
      for (final name in _metadata) ...[name, '$name.bak', '$name.tmp'],
    };
    for (final name in resources) {
      _checkName(name);
      for (final database in _databases) {
        if (name == database ||
            _sidecars.any((suffix) => name == database + suffix)) {
          names.add(database);
          names.addAll(_sidecars.map((suffix) => database + suffix));
        }
      }
    }
    final sorted = names.toList()..sort();
    final descriptions = <({String name, String kind, bool existed})>[];
    for (final name in sorted) {
      final target = _target(name);
      final kind = _directories.contains(name) ? 'directory' : 'file';
      final type = _type(target);
      if (type != FileSystemEntityType.notFound &&
          type !=
              (kind == 'file'
                  ? FileSystemEntityType.file
                  : FileSystemEntityType.directory)) {
        throw FileSystemException('Unexpected import resource type', target);
      }
      descriptions.add((
        name: name,
        kind: kind,
        existed: type != FileSystemEntityType.notFound,
      ));
    }
    final id = const Uuid().v4();
    final transaction = AppDataImportTransaction._(this, id);
    if (_type(transaction.directoryPath) != FileSystemEntityType.notFound) {
      throw FileSystemException(
        'Import directory already exists',
        transaction.directoryPath,
      );
    }
    runSqliteTransaction(_db, () {
      // Recheck under the write lock: a different journal connection may have
      // prepared an operation since the initial read-only admission check.
      checkReadyForImport();
      _db.execute(
        "INSERT INTO import_operations(id, sync_id, phase) VALUES (?, ?, 'preparing')",
        [id, syncOperationId],
      );
      for (final entry in descriptions) {
        _db.execute(
          "INSERT INTO import_resources(operation_id,name,kind,existed,phase) VALUES(?,?,?,?, 'prepared')",
          [id, entry.name, entry.kind, entry.existed ? 1 : 0],
        );
      }
    }, immediate: true);
    try {
      final directory = transaction.directoryPath;
      if (_type(directory) != FileSystemEntityType.notFound) {
        throw FileSystemException('Import directory already exists', directory);
      }
      Directory(directory).createSync();
      for (final name in ['before', 'staged', 'discarded']) {
        Directory(p.join(directory, name)).createSync();
      }
      for (final entry in descriptions) {
        if (!entry.existed) continue;
        final source = _target(entry.name);
        final before = await _fingerprint(source);
        final backup = transaction._backup(entry.name);
        await _copy(source, backup);
        final after = await _fingerprint(backup);
        if (before != after || before != await _fingerprint(source)) {
          throw FileSystemException(
            'Import resource changed during backup',
            source,
          );
        }
        _db.execute(
          'UPDATE import_resources SET before_hash=? WHERE operation_id=? AND name=?',
          [before, id, entry.name],
        );
        await transaction._event('backedUp', entry.name);
      }
      final manifest = _resourceManifest(
        _db.select(
          'SELECT * FROM import_resources WHERE operation_id=? ORDER BY name',
          [id],
        ),
      );
      _db.execute(
        "UPDATE import_operations SET phase='prepared', resource_manifest=? WHERE id=?",
        [manifest, id],
      );
      await transaction._event('prepared');
      return transaction;
    } catch (error, stack) {
      final failures = <DataSyncDiagnostic>[
        (stage: 'prepare import', error: error, stack: stack),
      ];
      // Preparation has not touched any live resource. Failed backup/observer
      // work may leave owned artifacts but cannot require restoring live data.
      try {
        _db.execute(
          "UPDATE import_operations SET phase='rolledBack' WHERE id=?",
          [id],
        );
        await cleanup(id);
      } catch (cleanupError, cleanupStack) {
        failures.add((
          stage: 'clean failed import preparation',
          error: cleanupError,
          stack: cleanupStack,
        ));
      }
      throw DataSyncImportFailure(
        commitState: DataSyncCommitState.notApplied,
        failures: failures,
        recoveryPath: transaction.directoryPath,
      );
    }
  }

  /// Startup only: no application writer or affected database may be open.
  Future<List<AppDataImportReceipt>> recoverPending() async {
    _checkOpen();
    final result = <AppDataImportReceipt>[];
    for (final original in _db.select(
      'SELECT * FROM import_operations ORDER BY rowid',
    )) {
      final id = _id(original['id']);
      final transaction = AppDataImportTransaction._(this, id);
      final phase = _phase(original);
      if (phase == 'preparing') {
        // No live mutation is allowed before the durable prepared transition.
        _db.execute(
          "UPDATE import_operations SET phase='rolledBack' WHERE id=?",
          [id],
        );
      } else if (phase != 'applied' && phase != 'rolledBack') {
        final failures = await transaction.restore();
        if (failures.isNotEmpty) {
          throw DataSyncImportFailure(
            commitState: DataSyncCommitState.recoveryRequired,
            failures: failures,
            recoveryPath: transaction.directoryPath,
          );
        }
        await transaction.markRolledBack();
      }
      final receipt = _receipt(_operation(id)!);
      try {
        await cleanup(id);
      } catch (error, stack) {
        throw DataSyncImportFailure(
          commitState: receipt.commitState,
          failures: [
            (stage: 'clean recovered import', error: error, stack: stack),
          ],
          recoveryPath: transaction.directoryPath,
        );
      }
      result.add(receipt);
    }
    return result;
  }

  /// Terminal cleanup never reads, replaces or removes a live resource.
  Future<void> cleanup(String id) async {
    _checkOpen();
    final row = _operation(_id(id));
    if (row == null) return;
    if (!const {'applied', 'rolledBack'}.contains(_phase(row))) {
      throw StateError('Cannot clean an unfinished import');
    }
    final transaction = AppDataImportTransaction._(this, id);
    final directory = transaction.directoryPath;
    if (_type(directory) != FileSystemEntityType.notFound) {
      _checkTree(directory);
      for (final entity in Directory(directory).listSync(followLinks: false)) {
        await _deleteOwned(directory, entity.path);
        await transaction._event('cleanupResource', p.basename(entity.path));
      }
      _checkPath(dataPath, directory);
      Directory(directory).deleteSync();
    }
    _db.execute('UPDATE import_operations SET cleaned=1 WHERE id=?', [id]);
    await transaction._event('cleaned');
    if (row['sync_id'] == null) {
      _db.execute('DELETE FROM import_operations WHERE id=?', [id]);
    }
  }

  /// The sync owner first persists its terminal state and clears its marker.
  Future<void> acknowledge(String id) async {
    _checkOpen();
    if (_operation(_id(id)) == null) return;
    await cleanup(id);
    _db.execute('DELETE FROM import_operations WHERE id=?', [id]);
  }

  void close() {
    if (_closed) return;
    _db.close();
    _closed = true;
  }

  Row? _operation(String id) {
    _checkOpen();
    final rows = _db.select('SELECT * FROM import_operations WHERE id=?', [id]);
    return rows.isEmpty ? null : rows.single;
  }

  List<Row> _resources(String id) {
    final operation =
        _operation(id) ??
        (throw StateError('Import transaction has been acknowledged'));
    final rows = _db.select(
      'SELECT * FROM import_resources WHERE operation_id=? ORDER BY name',
      [id],
    );
    for (final row in rows) {
      _checkName(row['name']);
      if (!const {'file', 'directory'}.contains(row['kind']) ||
          (row['kind'] == 'directory') != _directories.contains(row['name']) ||
          !const {0, 1}.contains(row['existed']) ||
          !const {
            'prepared',
            'changing',
            'installed',
            'restoring',
            'restored',
          }.contains(row['phase'])) {
        throw const FormatException('Invalid import resource journal');
      }
      final hash = row['before_hash'];
      if (_phase(operation) != 'preparing' &&
          (row['existed'] == 1
              ? hash is! String || !RegExp('^[a-f0-9]{64}\$').hasMatch(hash)
              : hash != null)) {
        throw const FormatException('Invalid import backup fingerprint');
      }
    }
    final names = rows.map((row) => row['name']).toSet();
    if (!_metadata.every(
          (name) =>
              names.contains(name) &&
              names.contains('$name.bak') &&
              names.contains('$name.tmp'),
        ) ||
        !_databases.every(
          (name) =>
              !names.contains(name) ||
              _sidecars.every((suffix) => names.contains(name + suffix)),
        )) {
      throw const FormatException('Incomplete import resource journal');
    }
    if (_phase(operation) != 'preparing' &&
        operation['resource_manifest'] != _resourceManifest(rows)) {
      throw const FormatException('Import resource manifest does not match');
    }
    return rows;
  }

  AppDataImportReceipt _receipt(Row row) {
    final phase = _phase(row);
    if (!const {'applied', 'rolledBack'}.contains(phase)) {
      throw StateError('Import has no terminal receipt');
    }
    final syncId = row['sync_id'];
    final time = row['committed_at'];
    if ((syncId != null && (syncId is! String || syncId.isEmpty)) ||
        (phase == 'applied'
            ? !isValidDataSyncCommitTime(time)
            : time != null)) {
      throw const FormatException('Invalid import receipt');
    }
    return AppDataImportReceipt(
      id: _id(row['id']),
      syncOperationId: syncId as String?,
      commitState: phase == 'applied'
          ? DataSyncCommitState.applied
          : DataSyncCommitState.notApplied,
      committedAt: time as int?,
    );
  }

  String _target(String resource) {
    _checkName(resource);
    final target = p.join(dataPath, resource);
    _checkPath(dataPath, target);
    return target;
  }
}
