import 'package:venera_unified/network/request_scope.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:venera_unified/foundation/background_keepalive.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/sync_configuration.dart';
import 'package:venera_unified/foundation/sync_preference_store.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/network/webdav.dart';
import 'package:uuid/uuid.dart';

import 'data_sync_commit.dart';
import 'data_sync_operation.dart';
import 'data_sync_snapshot.dart';
import 'data_sync_transfer.dart';
import 'data_sync_recovery.dart';
import 'data_sync_content.dart';
import 'data_sync_ownership.dart';

part 'data_sync_controller_auto.dart';
part 'data_sync_controller_recovery.dart';
part 'data_sync_controller_tasks.dart';

enum _DataSyncTask { upload, download }

/// Only unfinished commit work survives a failed task. The original transfer
/// must never be re-entered merely because its receipt could not be saved.
class _SyncCompletion {
  _SyncCompletion({
    required this.operation,
    required this.result,
    required this.settingsPending,
    this.resume,
  });

  DataSyncOperation operation;
  final Res<bool> result;
  bool settingsPending;
  bool configurationPending = false;
  Future<void> Function()? restoreConfiguration;
  Future<DataSyncCommitState> Function(RequestScope)? resume;
  bool preservePending = false;
  bool preserveLastAttempt = false;
  bool markerCleared = false;
  bool receiptResolved = false;
  String? receiptId;
  bool recoveredUpload = false;
  DataSyncCommitState? recoveredConfigurationState;
}

class DataSyncStatusSnapshot {
  const DataSyncStatusSnapshot({
    this.phase,
    this.conflict,
    this.isConfigured = false,
    required this.isEnabled,
    required this.isUploading,
    required this.isDownloading,
    required this.lastSyncTime,
    required this.lastError,
  });

  final bool isEnabled;
  final bool isConfigured;
  final bool isUploading;
  final bool isDownloading;
  final int lastSyncTime;
  final String? lastError;
  final SyncPhase? phase;
  final SyncConflict? conflict;

  bool get isSyncing =>
      phase == SyncPhase.checking || isUploading || isDownloading;

  bool get shouldShow => isConfigured || isEnabled || isSyncing;

  String get title => isSyncing ? 'Syncing Data' : 'Sync Data';

  String get formattedLastSyncTime => _formatTime(lastSyncTime);

  static String _formatTime(int timestamp) {
    final time = DateTime.fromMillisecondsSinceEpoch(timestamp);
    String twoDigits(int value) => value.toString().padLeft(2, '0');
    return '${time.year}-${twoDigits(time.month)}-${twoDigits(time.day)} '
        '${twoDigits(time.hour)}:${twoDigits(time.minute)}';
  }
}

class DataSyncController with ChangeNotifier {
  void _notify() => notifyListeners();
  DataSyncController({
    required SyncPreferenceStore preferences,
    required DataSyncTransfer Function() transfer,
    required Future<void> Function() saveSettings,
    required FutureOr<void> Function() persistImplicit,
    required void Function() Function(void Function()) observeChanges,
    DataSyncImportRecovery? importRecovery,
    DataSyncUploadRecovery? uploadRecovery,
    DataSyncContent? content,
    DataSyncOwnership? ownership,
    DateTime Function()? now,
    Timer Function(Duration, void Function())? createTimer,
    bool useV117WebDav = false,
  }) : _saveSettings = saveSettings,
       _persistImplicit = persistImplicit,
       _observeChanges = observeChanges,
       _importRecovery = importRecovery,
       _uploadRecovery = uploadRecovery,
       _content = content,
       _ownership = ownership,
       _useV117WebDav = useV117WebDav,
       _syncPreferences = preferences,
       _transferFactory = transfer,
       _clock = now ?? DateTime.now,
       _createTimer = createTimer ?? Timer.new;

  final SyncPreferenceStore _syncPreferences;

  final DataSyncTransfer Function() _transferFactory;

  DataSyncTransfer? _transfer;

  RequestScope? _transferScope;

  DataSyncTransfer get _dataTransfer => _transfer ??= _transferFactory();

  final Future<void> Function() _saveSettings;

  final FutureOr<void> Function() _persistImplicit;

  final DataSyncImportRecovery? _importRecovery;

  final DataSyncUploadRecovery? _uploadRecovery;

  final DataSyncContent? _content;

  final DataSyncOwnership? _ownership;

  final bool _useV117WebDav;

  bool _ownershipReady = false;

  bool _ownershipReleased = false;

  bool _disposalDrained = false;

  Future<void>? _closing;

  Object? _disposalFailure;

  StackTrace? _disposalStack;

  void _acquireOwnership() {
    if (_ownershipReleased || _disposalDrained) {
      throw StateError('Sync ownership is closing');
    }
    _ownership?.acquire();
    _ownershipReady = true;
  }

  bool _tryOwnership() {
    try {
      _acquireOwnership();
      return true;
    } catch (error, stack) {
      Log.error('Data Sync ownership', error, stack);
      _lastError = error.toString();
      if (!_disposed) notifyListeners();
      return false;
    }
  }

  bool _checkingContent = false;

  bool get _hasRecovery =>
      _importRecovery != null ||
      _uploadRecovery != null ||
      _content != null ||
      _ownership != null;

  bool _recoveryInitialized = false;

  bool _automaticRecoveryWait = false;

  Future<bool>? _recoveryPreparation;

  DataSyncFailure? _recoveryIoFailure;

  final _pendingRecoveryWork = <Future<void>>{};

  /// Subscribing must be atomic; the returned callback releases this subscription.
  final void Function() Function(void Function()) _observeChanges;

  final DateTime Function() _clock;

  final Timer Function(Duration, void Function()) _createTimer;

  bool _started = false;

  void Function()? _unsubscribe;

  /// Attach automatic synchronization once, after core services are ready.
  void start() {
    if (_disposed) {
      throw StateError('Cannot start a disposed DataSyncController');
    }
    if (_started) return;
    if (!_tryOwnership()) return;
    _started = true;
    try {
      _unsubscribe ??= _observeChanges(onDataChanged);
      checkForAutomaticSync(startup: true);
    } catch (_) {
      stop();
      final unsubscribe = _unsubscribe;
      _unsubscribe = null;
      unsubscribe?.call();
      rethrow;
    }
  }

  /// Stop automatic scheduling without canceling requested transfers.
  /// Keep observing local changes until dispose so edits made while the window
  /// is detached cannot be overwritten by a download after the next start.
  void stop() {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    _started = false;
  }

  void onDataChanged() {
    // Import notifications describe the downloaded snapshot, not local edits.
    if (_disposed || _publishingImported) return;
    _changeGeneration++;
    if (_phase == SyncPhase.current) {
      _phase = null;
      notifyListeners();
    }
    if (!hasConfiguration) return;
    if (!_tryOwnership()) return;
    if (!hasPendingChanges) {
      _syncPreferences.pending = true;
      unawaited(
        Future<void>.sync(_persistState)
            .catchError((Object error, StackTrace stack) {
              Log.error('Data Sync persistence', error, stack);
              if (!_disposed) {
                _lastError = error.toString();
                notifyListeners();
              }
            }),
      );
    }
    if (_started &&
        isEnabled &&
        currentMode == DataSyncMode.realtime &&
        !_exitHeld &&
        !_configuring) {
      if (_useV117WebDav && _conflict != null) return;
      if (_content == null && !_useV117WebDav) {
        unawaited(uploadData());
      } else {
        checkForAutomaticSync(startup: true);
      }
    }
  }

  DataSyncMode get currentMode => _syncPreferences.configuration.mode;

  int get currentIntervalMinutes =>
      _syncPreferences.configuration.intervalMinutes;

  bool get hasConfiguration => _validateConfig()?.isValid == true;

  bool get hasPendingChanges => _syncPreferences.pending;

  bool isCurrentConnection(List<String> config) {
    final active = _syncPreferences.configuration.connection;
    return active != null &&
        !active.isEmpty &&
        listEquals(config, [active.url, active.user, active.password]);
  }

  Timer? _scheduleTimer;

  bool _disposed = false;

  bool _configuring = false;

  bool _publishingImported = false;

  int _changeGeneration = 0;

  DataSyncCommitState _lastCommitState = DataSyncCommitState.notApplied;

  Future<DataSyncCommitState> Function(RequestScope)? _transferResume;

  DataSyncOperation? _ownedOperation;

  _SyncCompletion? _completion;

  DataSyncFailure? _recoveryFailure;

  DateTime? _lastRealtimeCheck;

  DateTime get _now => _clock();

  /// Called at startup and resume, independently of the home page being mounted.
  /// Timers only run in this process; overdue checks are caught up on next launch.
  void checkForAutomaticSync({bool startup = false}) {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    if (_hasRecovery && !_recoveryInitialized) {
      if (_started && !_disposed && !_exitHeld && !_automaticRecoveryWait) {
        _automaticRecoveryWait = true;
        unawaited(
          _prepareRecovery().then((failure) {
            _automaticRecoveryWait = false;
            if (failure == null && !_disposed && !_exitHeld) {
              checkForAutomaticSync(startup: startup);
            }
          }),
        );
      }
      return;
    }
    if (!_started ||
        _disposed ||
        _configuring ||
        _exitHeld ||
        _recoveryGuard() != null ||
        !isEnabled ||
        _activeTask != null) {
      return;
    }
    if (currentMode == DataSyncMode.realtime) {
      if (!startup &&
          _lastRealtimeCheck != null &&
          _now.difference(_lastRealtimeCheck!) < const Duration(minutes: 10)) {
        return;
      }
      _lastRealtimeCheck = _now;
    } else {
      final stored = _syncPreferences.lastAttempt;
      final last = stored is int
          ? DateTime.fromMillisecondsSinceEpoch(stored)
          : null;
      final interval = Duration(minutes: currentIntervalMinutes);
      // A clock moved backwards must not delay syncing indefinitely.
      final elapsed = last == null ? interval : _now.difference(last);
      final remaining = interval - (elapsed.isNegative ? interval : elapsed);
      if (remaining > Duration.zero) {
        _scheduleTimer = _createTimer(remaining, checkForAutomaticSync);
        return;
      }
    }
    // Do not download over local edits waiting for their next scheduled upload.
    final completion = _completion;
    if (completion != null) {
      // Resolve accepted work before consulting a baseline it may still own.
      // A first interrupted upload has no baseline until recovery confirms it.
      final upload = completion.operation.direction == DataSyncDirection.upload;
      unawaited(
        _startTask(upload ? _DataSyncTask.upload : _DataSyncTask.download),
      );
    } else if (_useV117WebDav) {
      unawaited(
        _startTask(
          hasPendingChanges ? _DataSyncTask.upload : _DataSyncTask.download,

          automatic: true,
        ),
      );
    } else if (_content == null) {
      unawaited(hasPendingChanges ? uploadData() : downloadData());
    } else if (!_checkingContent) {
      unawaited(_checkAutomaticContent());
    }
  }

  /// Restore the old endpoint only when the initial transfer did not apply.
  /// Once applied, failed persistence is resumed against the same draft.
  Future<Res<bool>> configure({
    required List<String> config,
    required String excludedFields,
    required DataSyncMode syncMode,
    required int minutes,
    required bool initialUpload,
  }) async {
    if (_disposed) return const Res.error('Sync service is disposed');
    if (_configuring) return const Res.error('Sync configuration is busy');
    if (_exitHeld) return const Res.error('Sync service is preparing to exit');
    if (_hasRecovery && !_recoveryInitialized) {
      if (await _prepareRecovery() case final failure?) return failure;
      if (_disposed) return const Res.error('Sync service is disposed');
      if (_configuring) return const Res.error('Sync configuration is busy');
      if (_exitHeld) {
        return const Res.error('Sync service is preparing to exit');
      }
    }
    if (_recoveryGuard() case final failure?) return Res.failure(failure);
    _configuring = true;
    final configurationDone = _configurationDone = Completer<void>();
    _scheduleTimer?.cancel();
    SyncPreferenceCheckpoint? previous;
    Object? previousSnapshot;
    var previousGeneration = _changeGeneration;
    var retainDraft = false;
    var result = const Res<bool>(true);
    final diagnostics = <DataSyncDiagnostic>[];
    try {
      while (_activeTask != null || _pendingTask != null) {
        await (_pendingTask ?? _activeTask!);
      }
      if (_disposed) {
        result = const Res.error('Sync service is disposed');
      } else {
        final pending = _completion;
        if (pending != null) {
          final operation = pending.operation;
          final sameDraft =
              listEquals(operation.connection, config) &&
              operation.excludedFields == excludedFields &&
              operation.mode == syncMode.name &&
              operation.intervalMinutes ==
                  SyncConfiguration.normalizeInterval(minutes);
          if (!sameDraft) {
            result = const Res.error(
              'Finish the pending sync before changing configuration',
            );
          } else {
            result = await _startTask(
              operation.direction == DataSyncDirection.upload
                  ? _DataSyncTask.upload
                  : _DataSyncTask.download,
            );
          }
        } else {
          previous = _syncPreferences.capture();
          previousGeneration = _changeGeneration;
          final sameConnection = _useV117WebDav && isCurrentConnection(config);
          previousSnapshot = _syncPreferences.snapshot;
          if (_useV117WebDav && !sameConnection) {
            _syncPreferences.snapshot = null;
          }
          _syncPreferences.applyDraft(config, excludedFields);
          final selected = config.isEmpty ? DataSyncMode.manual : syncMode;
          _syncPreferences.setSchedule(selected, minutes);
          _lastCommitState = DataSyncCommitState.notApplied;
          var transferred = false;
          if (config.isNotEmpty && !hasConfiguration) {
            result = const Res.error('Invalid WebDAV configuration');
          } else if (!sameConnection &&
              config.isNotEmpty &&
              syncMode != DataSyncMode.manual) {
            // This configuration was admitted before any exit barrier. Its
            // required transfer must finish even after public admissions close.
            result = initialUpload
                ? await _startTask(
                    _DataSyncTask.upload,
                    saveConfiguration: true,
                    previousConfiguration: previous,
                  )
                : await _startTask(
                    _DataSyncTask.download,
                    force: _useV117WebDav,
                    saveConfiguration: true,
                    previousConfiguration: previous,
                  );
            transferred = true;
            retainDraft = _lastCommitState != DataSyncCommitState.notApplied;
          }
          if (result.success) {
            _syncPreferences.lastAttempt = _now.millisecondsSinceEpoch;
            if (config.isEmpty) _syncPreferences.pending = false;
            if (!transferred) {
              await _persistConfiguration();
              if (!sameConnection || selected == DataSyncMode.manual) {
                _phase = null;
                _conflict = null;
              }
            }
            retainDraft = true;
          }
        }
      }
    } catch (error, stack) {
      Log.error('Data Sync', error, stack);
      result = Res.fromException(error, stack);
    } finally {
      try {
        if (!retainDraft && previous != null) {
          final checkpoint = previous;
          Future<void> restore() async {
            _syncPreferences.restore(checkpoint);
            if (_useV117WebDav) _syncPreferences.snapshot = previousSnapshot;
            if (_changeGeneration != previousGeneration && hasConfiguration) {
              _syncPreferences.pending = true;
            }
            await _persistConfiguration();
          }

          // A not-applied transfer may still own temporary-file cleanup. Its
          // continuation must not persist the rejected endpoint again.
          final completion = _completion;
          if (completion != null) {
            completion.settingsPending = false;
            completion.configurationPending = true;
            completion.restoreConfiguration = restore;
          }
          await restore();
          if (completion != null) {
            completion.restoreConfiguration = null;
            completion.configurationPending = false;
            if (completion.resume == null) {
              final finalization = await _finishCompletion(
                completion,
                retry: true,
                retainOriginalFailure: false,
              );
              if (finalization.error) {
                final failures = <DataSyncDiagnostic>[];
                _appendFailure(failures, 'configuration', result);
                _appendFailure(
                  failures,
                  'finish configuration rollback',
                  finalization,
                );
                result = Res.failure(
                  DataSyncFailure(
                    commitState: _lastCommitState,
                    failures: failures,
                  ),
                );
              }
            }
          }
        }
      } catch (error, stack) {
        Log.error('Data Sync rollback', error, stack);
        _appendFailure(diagnostics, 'configuration', result);
        _appendDiagnostic(diagnostics, 'restore configuration', error, stack);
        result = Res.failure(
          DataSyncFailure(commitState: _lastCommitState, failures: diagnostics),
        );
      } finally {
        _configuring = false;
        _configurationDone = null;
        configurationDone.complete();
        if (!_disposed) {
          _lastError = result.errorMessage;
          _lastRealtimeCheck = _now;
          if (currentMode == DataSyncMode.scheduled) checkForAutomaticSync();
          notifyListeners();
        }
      }
    }
    return result;
  }

  Future<void> waitForUpload() => _waitForTask(_DataSyncTask.upload);

  Future<void> waitForDownload() async {
    return _waitForTask(_DataSyncTask.download);
  }

  Future<void> _waitForTask(_DataSyncTask task) async {
    await _drainRecoveryPreparation();
    while (true) {
      Future<Res<bool>>? taskFuture;
      if (_pendingTaskType == task) {
        taskFuture = _pendingTask;
      } else if (_activeTaskType == task) {
        taskFuture = _activeTask;
      }
      if (taskFuture == null) {
        return;
      }
      await taskFuture;
    }
  }

  bool _isDownloading = false;

  bool get isDownloading => _isDownloading;

  bool _isUploading = false;

  bool get isUploading => _isUploading;

  Future<Res<bool>>? _activeTask;

  Future<Res<bool>>? _pendingTask;

  _DataSyncTask? _activeTaskType;

  _DataSyncTask? _pendingTaskType;

  bool _pendingTaskForce = false;

  String? _lastError;

  SyncPhase? _phase;

  SyncConflict? _conflict;

  String? get lastError => _lastError;

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _transferScope?.cancel();
    stop();
    final unsubscribe = _unsubscribe;
    _unsubscribe = null;
    try {
      unsubscribe?.call();
    } finally {
      super.dispose();
      if (_ownership != null) {
        unawaited(
          _closeOwned().catchError((Object error, StackTrace stack) {
            Log.error('Data Sync shutdown', error, stack);
          }),
        );
      }
    }
  }

  /// Detach immediately, then await accepted work, final persistence and native
  /// ownership release. Failed release can be retried without replaying writes.
  Future<void> closeAndWait() {
    dispose();
    return _ownership == null ? _flushPersistence() : _closeOwned();
  }

  Future<void> _closeOwned() {
    final closing = _closing;
    if (closing != null) return closing;
    return _closing = _closeOwnedNow().catchError((
      Object error,
      StackTrace stack,
    ) {
      if (!_ownershipReleased) _closing = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<void> _closeOwnedNow() async {
    if (!_disposalDrained) {
      try {
        await _flushPersistence();
      } catch (error, stack) {
        if (!identical(error, _recoveryIoFailure)) rethrow;
        // An already reported recovery error is not a running task. Retain it
        // for the caller while still flushing and closing concrete resources.
        _disposalFailure = error;
        _disposalStack = stack;
        await Future<void>.sync(_persistState);
        while (_pendingPersistence.isNotEmpty) {
          await Future.wait(List.of(_pendingPersistence));
        }
      }
      _disposalDrained = true;
    }
    await _content?.close();
    _ownership!.release();
    _ownershipReleased = true;
    if (_disposalFailure case final failure?) {
      Error.throwWithStackTrace(failure, _disposalStack!);
    }
  }

  DataSyncStatusSnapshot get statusSnapshot => DataSyncStatusSnapshot(
    phase: _phase,
    conflict: _conflict,
    isConfigured: hasConfiguration,
    isEnabled: isEnabled,
    isUploading: _isUploading,
    isDownloading: _isDownloading,
    lastSyncTime: _syncPreferences.lastSyncTime,
    lastError: _lastError,
  );

  bool get isEnabled => currentMode != DataSyncMode.manual && hasConfiguration;

  Future<Res<bool>> uploadData() async {
    if (_disposed) return const Res.error('Sync service is disposed');
    if (_exitHeld) return const Res.error('Sync service is preparing to exit');
    if (_configuring) return const Res.error('Sync configuration is busy');
    if (_hasRecovery && !_recoveryInitialized) {
      if (await _prepareRecovery() case final failure?) return failure;
    }
    if (_disposed) return const Res.error('Sync service is disposed');
    if (_exitHeld) return const Res.error('Sync service is preparing to exit');
    if (_configuring) return const Res.error('Sync configuration is busy');
    if (_recoveryGuard() case final failure?) return Res.failure(failure);
    if (_completion != null && _activeTask != null) return _activeTask!;
    if (_activeTaskType == _DataSyncTask.download) {
      return const Res(true);
    }
    if (_activeTask != null) {
      return _schedulePendingTask(_DataSyncTask.upload);
    }
    return _startTask(_DataSyncTask.upload);
  }

  Future<Res<bool>> downloadData({bool force = false}) async {
    if (_disposed) return const Res.error('Sync service is disposed');
    if (_exitHeld) return const Res.error('Sync service is preparing to exit');
    if (_configuring) return const Res.error('Sync configuration is busy');
    if (_hasRecovery && !_recoveryInitialized) {
      if (await _prepareRecovery() case final failure?) return failure;
    }
    if (_disposed) return const Res.error('Sync service is disposed');
    if (_exitHeld) return const Res.error('Sync service is preparing to exit');
    if (_configuring) return const Res.error('Sync configuration is busy');
    if (_recoveryGuard() case final failure?) return Res.failure(failure);
    if (_completion != null && _activeTask != null) return _activeTask!;
    if (_activeTask != null) {
      return _schedulePendingTask(_DataSyncTask.download, force: force);
    }
    return _startTask(_DataSyncTask.download, force: force);
  }

  Completer<void>? _configurationDone;

  Future<VoidCallback>? _exitPreparation;

  bool _exitHeld = false;
  bool _exitTransfersCancelled = false;

  int _exitGeneration = 0;

  /// Freeze admissions until the host exits or releases this preparation.
  /// Accepted configuration/transfer work is allowed to finish before saving.
  Future<VoidCallback> prepareForExit() {
    if (_disposed) return Future.error(StateError('Sync service is disposed'));
    final existing = _exitPreparation;
    if (existing != null) return existing;
    _exitHeld = true;
    _exitTransfersCancelled = false;
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    final generation = ++_exitGeneration;
    void release() {
      if (!_exitHeld || generation != _exitGeneration) return;
      _exitHeld = false;
      _exitTransfersCancelled = false;
      _exitPreparation = null;
      if (!_disposed) checkForAutomaticSync();
    }

    return _exitPreparation = _prepareForExit(release);
  }

  static const _exitTransferGraceTimeout = Duration(seconds: 15);

  Future<VoidCallback> _prepareForExit(VoidCallback release) async {
    final cancelTimer = _createTimer(_exitTransferGraceTimeout, () {
      _exitTransfersCancelled = true;
      _transferScope?.cancel();
    });
    try {
      try {
        await _drainRecoveryPreparation();
        final configuring = _configurationDone;
        if (configuring != null) await configuring.future;
        while (_activeTask != null || _pendingTask != null) {
          await (_pendingTask ?? _activeTask!);
        }
      } finally {
        cancelTimer.cancel();
      }
      await flushPersistence();
      return release;
    } catch (_) {
      release();
      rethrow;
    }
  }

  final _pendingPersistence = <Future<void>>{};

  /// Persist the latest state (also retrying an earlier failed background save)
  /// and drain writes accepted while flushing. This does not stop scheduling.
  Future<void> flushPersistence() =>
      _disposed && _ownership != null ? _closeOwned() : _flushPersistence();
}
