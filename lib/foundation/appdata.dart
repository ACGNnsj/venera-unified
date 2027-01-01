import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/sync_configuration.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_profile.dart';
import 'package:venera_unified/foundation/tv_reader_policy.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/foundation/app_data_sync_fields.dart';
import 'package:venera_unified/foundation/comic_layout.dart';
import 'package:venera_unified/foundation/reader_settings.dart';
import 'package:venera_unified/foundation/reader_preferences.dart';
import 'package:venera_unified/foundation/reader_preference_settings.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/init.dart';
import 'package:venera_unified/foundation/log.dart';

part 'appdata_settings.dart';

class Appdata with Init {
  Appdata._create();

  final Settings settings = Settings._create();

  bool _hadExistingData = false;

  /// Captured before startup creates a new device ID or settings file.
  bool get hadExistingData => _hadExistingData;

  var searchHistory = <String>[];

  Future<void>? _writeQueue;

  /// A failed write kept its memory state; the next successful write must
  /// still emit the sync request the failed attempt skipped.
  bool _syncRequestPending = false;

  /// Set when `appdata.json` failed to load with no recoverable backup and
  /// could not be quarantined by rename. While set, saves must not overwrite
  /// the untouched corrupt file.
  bool _preserveCorruptAppdata = false;

  /// Same protection for a corrupt `implicitData.json` that could not be
  /// quarantined by rename.
  bool _preserveCorruptImplicitData = false;

  @visibleForTesting
  bool get isPreservingCorruptAppdata => _preserveCorruptAppdata;

  @visibleForTesting
  bool get isPreservingCorruptImplicitData => _preserveCorruptImplicitData;

  @visibleForTesting
  Future<bool> Function(File file)? debugPreserveCorruptFileHook;

  FutureOr<void> Function()? _syncDataRequestHandler;

  void registerSyncDataRequestHandler(FutureOr<void> Function()? handler) {
    _syncDataRequestHandler = handler;
  }

  /// Legacy save entry. New edits must use [updateSettings] so memory changes
  /// happen after admission as well. The path is fixed at admission; capture
  /// the contents after earlier edits have finished, not ahead of the queue.
  Future<void> saveData([bool sync = true]) =>
      AppDataOperations.instance.access(() {
        final path = App.dataPath;
        return _enqueueWrite(() async {
          final persisted = await _writeAppData(
            path,
            _appDataContents(jsonEncode(toJson())),
          );
          if (persisted) {
            _requestSync(sync);
          }
        });
      });

  /// Edit an isolated draft inside admitted, serialized work, then await its
  /// persistence. The callback must be synchronous and use the supplied draft;
  /// callers capture mutable inputs before submitting. Retained draft references
  /// cannot change the published settings after the callback returns.
  Future<T> updateSettings<T>(
    T Function(Settings settings) change, {
    bool sync = true,
    Object? Function(Map<String, String> contents)? beforePersist,
    // Initialization repairs can avoid rewriting an unchanged snapshot. Normal
    // saves keep this true so retrying an already-published value writes again.
    bool persistIfUnchanged = true,
  }) => _edit(
    (draft, _) {
      final previousExclusions = jsonEncode(draft['disableSyncFields']);
      final result = change(draft);
      _requireSynchronousEdit(result);
      final exclusions = draft['disableSyncFields'];
      // Preserve malformed legacy values during unrelated edits, but never
      // accept a newly malformed filter from an explicit settings mutation.
      if (exclusions is! String &&
          jsonEncode(exclusions) != previousExclusions) {
        throw const FormatException('Sync exclusions must be a string');
      }
      return result;
    },
    sync: sync,
    beforePersist: beforePersist,
    persistIfUnchanged: persistIfUnchanged,
  );

  /// Serialize storage recovery with settings writers. The callback receives
  /// the admitted directory and must not re-enter an Appdata writer.
  Future<void> runPersistenceMaintenance(
    Future<void> Function(String) action,
  ) => AppDataOperations.instance.access(() {
    final path = App.dataPath;
    return _enqueueWrite(() => action(path));
  });

  /// Restore only an operation's captured fields, preserving unrelated values.
  /// A recovery owner using persist:false must subsequently finish durability.
  Future<void> restoreSettingsFields(
    Map<String, dynamic> fields, {
    bool persist = true,
  }) {
    final snapshot = jsonEncode(fields);
    return _edit(
      (draft, _) {
        final values = jsonDecode(snapshot) as Map<String, dynamic>;
        for (final entry in values.entries) {
          draft[entry.key] = entry.value;
        }
      },
      sync: false,
      persist: persist,
    );
  }

  Future<T> _edit<T>(
    T Function(Settings, List<String>) change, {
    required bool sync,
    bool persist = true,
    bool persistIfUnchanged = true,
    bool requirePersistence = false,
    Object? Function(Map<String, String> contents)? beforePersist,
  }) => AppDataOperations.instance.access(() {
    final path = App.dataPath;
    return _enqueueWrite(() async {
      final before = jsonDecode(jsonEncode(toJson())) as Map<String, dynamic>;
      final draft = Settings._create().._batchDepth = 1;
      draft._data
        ..clear()
        ..addAll(
          jsonDecode(jsonEncode(before['settings'])) as Map<String, dynamic>,
        );
      final history = List<String>.from(before['searchHistory'] as List);
      final result = change(draft, history);
      _requireSynchronousEdit(result);
      final snapshot = jsonEncode({
        'settings': draft._data,
        'searchHistory': history,
      });
      final contents = _appDataContents(snapshot);
      if (beforePersist != null) {
        _requireSynchronousEdit(beforePersist(Map.unmodifiable(contents)));
      }
      final published = jsonDecode(snapshot) as Map<String, dynamic>;
      final settingsChanged = _applyChangedFields(
        settings._data,
        before['settings'] as Map<String, dynamic>,
        published['settings'] as Map<String, dynamic>,
      );
      final historyChanged = !listEquals(
        before['searchHistory'] as List,
        published['searchHistory'] as List,
      );
      if (historyChanged) {
        searchHistory = List<String>.from(published['searchHistory'] as List);
      }
      // Persistence can partially commit. Keep the applied memory state and
      // report the real failure rather than restoring an unrelated snapshot.
      var persistedWrite = false;
      try {
        if (persist &&
            (persistIfUnchanged || settingsChanged || historyChanged)) {
          persistedWrite = await _writeAppData(
            path,
            contents,
            throwIfPreserved: requirePersistence,
          );
        }
      } catch (_) {
        if (sync && (settingsChanged || historyChanged)) {
          _syncRequestPending = true;
        }
        rethrow;
      } finally {
        if (settingsChanged || draft._notificationPending) {
          settings.notifyListeners();
        }
      }
      final requestSync =
          sync &&
          (!persist || persistedWrite) &&
          (settingsChanged ||
              historyChanged ||
              (persistedWrite && _syncRequestPending));
      if (requestSync) _syncRequestPending = false;
      _requestSync(requestSync);
      return result;
    });
  });

  // Preserve unchanged legacy collection references until their writers have
  // migrated too. Publishing an unrelated edit must not detach those values.
  bool _applyChangedFields(
    Map<String, dynamic> target,
    Map<String, dynamic> before,
    Map<String, dynamic> after,
  ) {
    var changed = false;
    for (final key in before.keys) {
      if (!after.containsKey(key)) {
        target.remove(key);
        changed = true;
      }
    }
    for (final entry in after.entries) {
      if (!before.containsKey(entry.key) ||
          jsonEncode(before[entry.key]) != jsonEncode(entry.value)) {
        target[entry.key] = entry.value;
        changed = true;
      }
    }
    return changed;
  }

  void _requireSynchronousEdit(Object? result) {
    if (result is! Future) return;
    // An accidental async callback may already be running. Its draft stays
    // detached, and its eventual error must not become an unhandled error.
    unawaited(
      result.then<void>(
        (_) {},
        onError: (Object error, StackTrace stack) {
          Log.error('Appdata', error, stack);
        },
      ),
    );
    throw ArgumentError('Appdata edit callbacks must be synchronous');
  }

  void _requestSync(bool sync) {
    final handler = _syncDataRequestHandler;
    if (sync && handler != null) {
      AppDataOperations.instance.publish(() => unawaited(Future.sync(handler)));
    }
  }

  Future<void> addSearchHistory(String keyword) => _edit((_, history) {
    if (history.contains(keyword)) {
      history.remove(keyword);
    }
    history.insert(0, keyword);
    if (history.length > 50) {
      history.removeLast();
    }
  }, sync: true);

  Future<void> removeSearchHistory(String keyword) => _edit((_, history) {
    history.remove(keyword);
  }, sync: true);

  Future<void> clearSearchHistory() => _edit((_, history) {
    history.clear();
  }, sync: true);

  Map<String, dynamic> toJson() {
    return {'settings': settings._data, 'searchHistory': searchHistory};
  }

  List<String> splitField(String merged) => splitAppDataFields(merged);

  /// Following fields are related to device-specific data and should not be synced.
  static const _disableSync = appDataLocalFields;

  static const _archiveSyncFields = appDataOptionalArchiveFields;

  /// Apply imported data and acknowledge its actual persistence. Importing a
  /// remote snapshot must not announce the same data as a new local edit.
  Future<void> syncData(Map<String, dynamic> data) {
    final snapshot = jsonEncode(data);
    return _edit(
      (draft, history) {
        final data = jsonDecode(snapshot) as Map<String, dynamic>;
        if (data['settings'] is Map) {
          var settings = data['settings'] as Map<String, dynamic>;

          List<String> customDisableSync = splitField(
            SyncConfiguration.readExcludedFields(draft['disableSyncFields']),
          );

          final archiveSyncEnabled = draft["backupWebdavSyncEnabled"] == true;

          for (var key in settings.keys) {
            if (_archiveSyncFields.contains(key)) {
              if (archiveSyncEnabled) {
                draft[key] = settings[key];
              }
              continue;
            }
            if (!_disableSync.contains(key) &&
                !customDisableSync.contains(key)) {
              draft[key] = settings[key];
            }
          }
          // Older backups contain only the words. Their original policy must not
          // accidentally inherit a newer local rule with the same spelling.
          for (final entry in appDataKeywordOptionFields.entries) {
            if (settings.containsKey(entry.key) &&
                !settings.containsKey(entry.value) &&
                !customDisableSync.contains(entry.key)) {
              draft[entry.value] = <String, String>{};
            }
          }
        }
        history
          ..clear()
          ..addAll(List<String>.from(data['searchHistory'] ?? []));
      },
      sync: false,
      requirePersistence: true,
    );
  }

  AppdataImportCheckpoint captureImportCheckpoint() =>
      AppdataImportCheckpoint._(jsonEncode(toJson()));

  /// Restore every imported setting, including removal of newly introduced
  /// keys, before acknowledging that an archive rollback has completed.
  Future<void> restoreImportCheckpoint(
    AppdataImportCheckpoint checkpoint, {
    bool persist = true,
  }) => _edit(
    (draft, history) {
      final data = jsonDecode(checkpoint.json) as Map<String, dynamic>;
      history
        ..clear()
        ..addAll(List<String>.from(data['searchHistory'] as List));
      draft._restoreImportData(data['settings'] as Map<String, dynamic>);
    },
    sync: false,
    persist: persist,
    requirePersistence: persist,
  );

  var implicitData = <String, dynamic>{};

  Future<T> _enqueueWrite<T>(Future<T> Function() write) {
    final previous = _writeQueue;
    final completed = Completer<void>();
    // Register before calling user code, including when the queue is idle.
    // Drop an idle tail so later work does not retain its old caller's Zone.
    _writeQueue = completed.future;
    final next = previous == null
        ? Future<T>.sync(write)
        : previous.then((_) => write());
    void finish() {
      if (identical(_writeQueue, completed.future)) _writeQueue = null;
      completed.complete();
    }

    unawaited(
      next.then<void>(
        (_) => finish(),
        onError: (Object error, StackTrace stack) {
          try {
            Log.error('Appdata', error, stack);
          } finally {
            finish();
          }
        },
      ),
    );
    return next;
  }

  Map<String, String> _appDataContents(String data) {
    final json = jsonDecode(data) as Map<String, dynamic>;
    final contents = {'appdata.json': data};
    final disableSyncFields = SyncConfiguration.readExcludedFields(
      json['settings']['disableSyncFields'],
    );
    if (disableSyncFields.isNotEmpty) {
      for (final field in splitField(disableSyncFields)) {
        json['settings'].remove(field);
      }
      contents['syncdata.json'] = jsonEncode(json);
    }
    return contents;
  }

  Future<bool> _writeAppData(
    String path,
    Map<String, String> contents, {
    bool throwIfPreserved = false,
  }) async {
    if (_preserveCorruptAppdata) {
      if (throwIfPreserved) {
        throw StateError(
          'Corrupt appdata.json is preserved untouched this session',
        );
      }
      Log.warning(
        'Appdata',
        'Save skipped: corrupt appdata.json could not be quarantined and is '
            'preserved untouched',
      );
      return false;
    }
    final futures = <Future<void>>[];
    final failures = <AppdataWriteDiagnostic>[];
    Future<void> write(File file, String content) async {
      try {
        await _writeTextAtomically(file, content);
      } catch (error, stack) {
        failures.add((path: file.path, error: error, stack: stack));
      }
    }

    for (final entry in contents.entries) {
      futures.add(write(File(FilePath.join(path, entry.key)), entry.value));
    }

    await Future.wait(futures);
    if (failures.length == 1) {
      Error.throwWithStackTrace(failures.single.error, failures.single.stack);
    }
    if (failures.isNotEmpty) throw AppdataWriteFailure(failures);
    return true;
  }

  Future<void> writeImplicitData() => AppDataOperations.instance.access(() {
    final file = File(FilePath.join(App.dataPath, 'implicitData.json'));
    return _enqueueWrite(() async {
      if (_preserveCorruptImplicitData) {
        Log.warning(
          'Appdata',
          'Implicit data save skipped: corrupt implicitData.json could not '
              'be quarantined and is preserved untouched',
        );
        return;
      }
      await _writeTextAtomically(file, jsonEncode(implicitData));
    });
  });

  Future<T> updateImplicit<T>(
    T Function(Map<String, dynamic> data) change, {
    bool publishAfterPersist = false,
  }) => AppDataOperations.instance.access(() {
    final file = File(FilePath.join(App.dataPath, 'implicitData.json'));
    return _enqueueWrite(() async {
      final before =
          jsonDecode(jsonEncode(implicitData)) as Map<String, dynamic>;
      final draft = jsonDecode(jsonEncode(before)) as Map<String, dynamic>;
      final result = change(draft);
      _requireSynchronousEdit(result);
      final snapshot = jsonEncode(draft);
      void publish() => _applyChangedFields(
        implicitData,
        before,
        jsonDecode(snapshot) as Map<String, dynamic>,
      );
      if (!publishAfterPersist) publish();
      if (_preserveCorruptImplicitData) {
        if (publishAfterPersist) {
          throw StateError(
            'Corrupt implicitData.json is preserved untouched this session',
          );
        }
        Log.warning(
          'Appdata',
          'Implicit data save skipped: corrupt implicitData.json could not '
              'be quarantined and is preserved untouched',
        );
      } else {
        await _writeTextAtomically(file, snapshot);
      }
      if (publishAfterPersist) publish();
      return result;
    });
  });

  @override
  Future<void> init() => AppDataOperations.instance.access(super.init);

  @override
  Future<void> retryInit() =>
      AppDataOperations.instance.access(super.retryInit);

  @override
  Future<void> doInit() {
    var dataPath = App.dataPath;
    return _enqueueWrite(() async {
      // implicitData 与 appdata/deviceId 无数据依赖，两文件并行加载；
      // 异常归属仍按 appdata 支优先，且都在 doInit 返回前 join。
      final appDataLoad = _loadAppData(dataPath);
      final implicitLoad = _loadImplicitData(dataPath);
      Object? appDataError;
      StackTrace? appDataStack;
      try {
        _hadExistingData = await appDataLoad;
        final deviceId = settings['deviceId'];
        if (deviceId is! String || deviceId.isEmpty) {
          settings._data["deviceId"] = const Uuid().v4();
          if (!_preserveCorruptAppdata) {
            await _writeAppData(
              dataPath,
              _appDataContents(jsonEncode(toJson())),
            );
          }
        }
      } catch (error, stack) {
        appDataError = error;
        appDataStack = stack;
      }
      try {
        await implicitLoad;
      } catch (error, stack) {
        if (appDataError == null) {
          appDataError = error;
          appDataStack = stack;
        }
      }
      if (appDataError != null) {
        Error.throwWithStackTrace(appDataError, appDataStack!);
      }
    });
  }

  @visibleForTesting
  Future<void> loadDataForTesting(String dataPath) =>
      AppDataOperations.instance.access(
        () => _enqueueWrite(() async {
          _hadExistingData = await _loadAppData(dataPath);
        }),
      );

  @visibleForTesting
  Future<void> loadImplicitDataForTesting(String dataPath) => AppDataOperations
      .instance
      .access(() => _enqueueWrite(() => _loadImplicitData(dataPath)));

  Future<bool> _loadAppData(String dataPath) async {
    _preserveCorruptAppdata = false;
    final primary = File(FilePath.join(dataPath, 'appdata.json'));
    final candidates = [
      primary,
      File('${primary.path}.bak'),
      File(FilePath.join(dataPath, 'syncdata.json')),
    ];
    File? loadedFrom;
    var primaryInvalid = false;

    for (final candidate in candidates) {
      if (!await candidate.exists()) {
        continue;
      }
      try {
        final decoded = _decodeAppData(await candidate.readAsString());
        for (final entry in decoded.settings.entries) {
          if (entry.value != null) {
            settings[entry.key] = entry.value;
          }
        }
        searchHistory = decoded.searchHistory;
        loadedFrom = candidate;
        break;
      } catch (error, stackTrace) {
        Log.error(
          "Appdata",
          "Failed to load ${candidate.path}",
          '$error\n$stackTrace',
        );
        if (candidate.path == primary.path) {
          primaryInvalid = true;
        }
      }
    }

    if (loadedFrom == null) {
      if (primaryInvalid) {
        final preserved = await _preserveCorruptFile(primary);
        if (!preserved) {
          _preserveCorruptAppdata = true;
          Log.warning(
            'Appdata',
            'Corrupt appdata.json preserved in place; saves are blocked '
                'from overwriting it this session',
          );
        }
      }
      return false;
    }
    if (loadedFrom.path == primary.path) {
      return true;
    }

    if (primaryInvalid) {
      await _preserveCorruptFile(primary);
    }
    await _writeTextAtomically(
      primary,
      await loadedFrom.readAsString(),
      createBackup: false,
    );
    Log.info("Appdata", "Recovered appdata from ${loadedFrom.path}");
    return true;
  }

  ({Map<String, dynamic> settings, List<String> searchHistory}) _decodeAppData(
    String content,
  ) {
    final decoded = jsonDecode(content);
    if (decoded is! Map) {
      throw const FormatException('Appdata root must be an object');
    }
    final rawSettings = decoded['settings'];
    if (rawSettings is! Map) {
      throw const FormatException('Appdata settings must be an object');
    }
    final normalizedSettings = <String, dynamic>{};
    for (final entry in rawSettings.entries) {
      if (entry.key is String) {
        normalizedSettings[entry.key as String] = entry.value;
      }
    }

    final rawSearchHistory = decoded['searchHistory'];
    if (rawSearchHistory != null && rawSearchHistory is! List) {
      throw const FormatException('Appdata searchHistory must be a list');
    }
    return (
      settings: normalizedSettings,
      searchHistory: rawSearchHistory == null
          ? <String>[]
          : rawSearchHistory.whereType<String>().toList(),
    );
  }

  Future<void> _loadImplicitData(String dataPath) async {
    _preserveCorruptImplicitData = false;
    final primary = File(FilePath.join(dataPath, 'implicitData.json'));
    final candidates = [primary, File('${primary.path}.bak')];
    var primaryInvalid = false;
    for (final candidate in candidates) {
      if (!await candidate.exists()) {
        continue;
      }
      try {
        final decoded = jsonDecode(await candidate.readAsString());
        if (decoded is! Map) {
          throw const FormatException('Implicit data root must be an object');
        }
        implicitData = Map<String, dynamic>.from(decoded);
        if (candidate.path != primary.path) {
          await _preserveCorruptFile(primary);
          await _writeTextAtomically(
            primary,
            await candidate.readAsString(),
            createBackup: false,
          );
          Log.info("Appdata", "Recovered implicit data from ${candidate.path}");
        }
        return;
      } catch (error, stackTrace) {
        Log.error(
          "Appdata",
          "Failed to load ${candidate.path}",
          '$error\n$stackTrace',
        );
        if (candidate.path == primary.path) {
          primaryInvalid = true;
        }
      }
    }
    if (primaryInvalid && await primary.exists()) {
      final preserved = await _preserveCorruptFile(primary);
      if (!preserved) {
        _preserveCorruptImplicitData = true;
        Log.warning(
          'Appdata',
          'Corrupt implicitData.json preserved in place; saves are blocked '
              'from overwriting it this session',
        );
      }
    }
  }

  Future<void> _writeTextAtomically(
    File target,
    String content, {
    bool createBackup = true,
  }) async {
    await target.parent.create(recursive: true);
    final temporary = File('${target.path}.tmp');
    await temporary.writeAsString(content, flush: true);

    try {
      if (createBackup && await target.exists()) {
        await target.copy('${target.path}.bak');
      }
      try {
        await temporary.rename(target.path);
      } on FileSystemException {
        await target.deleteIgnoreError();
        await temporary.rename(target.path);
      }
    } finally {
      await temporary.deleteIgnoreError();
    }
  }

  Future<bool> _preserveCorruptFile(File file) async {
    if (!await file.exists()) {
      return true;
    }
    final hook = debugPreserveCorruptFileHook;
    if (hook != null) {
      return hook(file);
    }
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final destination = '${file.path}.corrupt-$timestamp';
    try {
      await file.rename(destination);
      Log.warning("Appdata", "Preserved invalid data as $destination");
      return true;
    } catch (error, stackTrace) {
      Log.error("Appdata", "Failed to preserve ${file.path}", stackTrace);
      return false;
    }
  }
}
