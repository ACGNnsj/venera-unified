part of 'data_sync_controller.dart';

extension _DataSyncControllerRecovery on DataSyncController {
  WebDavEndpoint? _validateConfig() {
    final connection = _syncPreferences.configuration.connection;
    return connection == null
        ? null
        : WebDavEndpoint(
            url: connection.url,
            user: connection.user,
            password: connection.password,
          );
  }

  FutureOr<void> _persistState() {
    if (_ownership != null) {
      if (_disposalDrained || (_disposed && !_ownershipReady)) return null;
      _acquireOwnership();
    }
    final result = _persistImplicit();
    if (result is! Future<void>) return null;
    late Future<void> tracked;
    tracked = result.whenComplete(() => _pendingPersistence.remove(tracked));
    _pendingPersistence.add(tracked);
    return tracked;
  }

  Future<void> _flushPersistence() async {
    if (_disposed) {
      // Accepted transfers can still own journal reads and committed follow-up
      // writes. Their implementation uses _persistState, never this flush.
      final configuring = _configurationDone;
      if (configuring != null) await configuring.future;
      while (_activeTask != null || _pendingTask != null) {
        await (_pendingTask ?? _activeTask!);
      }
    }
    await _drainRecoveryPreparation();
    await Future<void>.sync(_persistState);
    while (_pendingPersistence.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_pendingPersistence));
    }
  }

  /// Both files must settle before commit or rollback. A failure writing one
  /// must not prevent attempting to restore the other.
  Future<void> _persistConfiguration({void Function()? settingsSaved}) async {
    final failures = <DataSyncDiagnostic>[];
    Future<void> save(String stage, FutureOr<void> Function() action) async {
      try {
        await action();
      } catch (error, stack) {
        _appendDiagnostic(failures, stage, error, stack);
      }
    }

    await Future.wait([
      save('save implicit sync state', _persistState),
      save('save sync settings', () async {
        await _saveSettings();
        settingsSaved?.call();
      }),
    ]);
    if (failures.isNotEmpty) {
      throw DataSyncFailure(commitState: _lastCommitState, failures: failures);
    }
  }

  Future<Res<bool>?> _prepareRecovery() async {
    Future<bool>? preparation;
    try {
      _acquireOwnership();
      if (!_hasRecovery || _recoveryInitialized) return null;
      preparation = _recoveryPreparation ??= _loadImportRecovery();
      _recoveryInitialized = await preparation;
      _recoveryIoFailure = null;
      return null;
    } catch (error, stack) {
      final failure = _retainRecoveryIoFailure(
        'read import recovery',
        error,
        stack,
        commitState: DataSyncCommitState.recoveryRequired,
      );
      _lastError = failure.message;
      if (!_disposed) _notify();
      return Res.failure(failure);
    } finally {
      if (identical(_recoveryPreparation, preparation)) {
        _recoveryPreparation = null;
      }
    }
  }

  DataSyncFailure _retainRecoveryIoFailure(
    String stage,
    Object error,
    StackTrace stack, {
    DataSyncCommitState? commitState,
  }) {
    final failures = <DataSyncDiagnostic>[];
    _appendDiagnostic(failures, stage, error, stack);
    return _recoveryIoFailure = DataSyncFailure(
      commitState: commitState ?? _lastCommitState,
      failures: failures,
    );
  }

  Future<void> _drainRecoveryPreparation() async {
    final preparation = _recoveryPreparation;
    if (preparation != null) {
      try {
        await preparation;
      } catch (error, stack) {
        _retainRecoveryIoFailure(
          'read import recovery',
          error,
          stack,
          commitState: DataSyncCommitState.recoveryRequired,
        );
      }
    }
    while (_pendingRecoveryWork.isNotEmpty) {
      await Future.wait(List<Future<void>>.of(_pendingRecoveryWork));
    }
    if (_recoveryIoFailure case final failure?) throw failure;
  }

  Future<T> _trackRecoveryIo<T>(String stage, FutureOr<T> Function() action) {
    final result = Future<T>.sync(action);
    late Future<void> tracked;
    tracked = result
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            _retainRecoveryIoFailure(stage, error, stack);
          },
        )
        .whenComplete(() => _pendingRecoveryWork.remove(tracked));
    _pendingRecoveryWork.add(tracked);
    return result;
  }

  Future<void> _acknowledgeReceipt(String id) => _trackRecoveryIo(
    'acknowledge import receipt',
    () => _importRecovery!.acknowledge(id),
  );

  Future<List<DataSyncImportReceipt>> _readImportReceipts() =>
      _trackRecoveryIo('read import receipt', _importRecovery!.readReceipts);

  Future<bool> _loadImportRecovery() async {
    if (_useV117WebDav) return true;
    final raw = _syncPreferences.pendingOperation;
    DataSyncOperation? operation;
    if (raw != null) {
      try {
        operation = DataSyncOperation.fromJson(raw);
      } on FormatException {
        return true; // The synchronous guard retains the corrupt marker.
      }
    }
    final unstartedDownload = _content == null
        ? false
        : await _trackRecoveryIo(
            'recover synchronized content',
            () => _content.recover(operation),
          );
    if (_disposed || _exitHeld) return false;
    if (operation != null) {
      if (operation.direction == DataSyncDirection.upload) {
        if (operation.version >= 3 && _uploadRecovery != null) {
          _installRecoveredUpload(operation);
        }
        return true;
      }
      if (operation.version < 2) {
        return true;
      }
    }
    if (operation == null && _uploadRecovery != null) {
      final uploads = _uploadRecovery;
      final ids = await _trackRecoveryIo(
        'read upload receipts',
        uploads.listTerminalUploadOperations,
      );
      for (final id in ids) {
        if (_disposed || _exitHeld) return false;
        await _trackRecoveryIo(
          'acknowledge upload receipt',
          () => uploads.acknowledgeUpload(id),
        );
      }
      if (_disposed || _exitHeld) return false;
    }
    final recovery = _importRecovery;
    if (recovery == null) return true;
    final receipts = await _readImportReceipts();
    if (_disposed || _exitHeld) return false;
    if (operation == null) {
      // The controller marker was durably removed before an interrupted ack.
      // Cleaning terminal owned receipts says nothing about local dirty state.
      for (final receipt in receipts) {
        if (_disposed || _exitHeld) return false;
        if (receipt.syncOperationId != null &&
            receipt.commitState != DataSyncCommitState.recoveryRequired) {
          await _acknowledgeReceipt(receipt.id);
        }
      }
      return !_disposed && !_exitHeld;
    }
    final matches = receipts
        .where((receipt) => receipt.syncOperationId == operation!.id)
        .toList();
    if (matches.length != 1 && !(matches.isEmpty && unstartedDownload)) {
      return true;
    }
    final receipt = matches.isEmpty ? null : matches.single;
    final state = receipt?.commitState ?? DataSyncCommitState.notApplied;
    if (state == DataSyncCommitState.recoveryRequired ||
        (state == DataSyncCommitState.applied &&
            !receipt!.hasValidCommitTime)) {
      return true;
    }
    final restored = operation.copyWith(commitState: state);
    final completion =
        _SyncCompletion(
            operation: restored,
            result: const Res(true),
            settingsPending: state == DataSyncCommitState.applied,
          )
          ..preservePending = true
          ..receiptResolved = true
          ..receiptId = receipt?.id;
    if (state == DataSyncCommitState.applied) {
      _syncPreferences.applyDraft(
        operation.connection,
        operation.excludedFields,
      );
      _syncPreferences.setSchedule(
        DataSyncMode.values.byName(operation.mode),
        operation.intervalMinutes,
      );
      var notified = false;
      var recorded = false;
      completion.resume = (_) async {
        if (!notified) {
          _publishImported(recovery.notifyImported);
          notified = true;
        }
        if (!recorded) {
          await recovery.recordSyncTime(receipt!.committedAt!);
          recorded = true;
        }
        return DataSyncCommitState.applied;
      };
    } else if (operation.configurationChange) {
      completion.configurationPending = true;
      completion.preserveLastAttempt = true;
      completion.restoreConfiguration = () async {
        _syncPreferences.restore(operation!.previousConfiguration!);
        // A restarted generation cannot establish that there were no edits.
        _syncPreferences.pending = true;
        await _persistConfiguration();
      };
    }
    _syncPreferences.pending = true;
    _lastCommitState = state;
    _ownedOperation = restored;
    _completion = completion;
    _recoveryFailure = null;
    return true;
  }

  WebDavEndpoint _operationEndpoint(DataSyncOperation operation) {
    if (operation.connection.length != 3) {
      throw const FormatException('Missing original sync endpoint');
    }
    return WebDavEndpoint(
      url: operation.connection[0],
      user: operation.connection[1],
      password: operation.connection[2],
    );
  }

  void _installRecoveredUpload(DataSyncOperation operation) {
    final endpoint = _operationEndpoint(operation);
    final uncertain = operation.copyWith(
      commitState: DataSyncCommitState.recoveryRequired,
      followUpComplete: false,
    );
    final completion =
        _SyncCompletion(
            operation: uncertain,
            result: const Res(true),
            settingsPending: false,
            resume: (scope) => _trackRecoveryIo(
              'recover upload',
              () => _uploadRecovery!.recoverUpload(
                endpoint,
                syncOperationId: operation.id,
                scope: scope,
              ),
            ),
          )
          ..preservePending = true
          ..recoveredUpload = true;
    _ownedOperation = uncertain;
    _completion = completion;
    _lastCommitState = DataSyncCommitState.recoveryRequired;
    _syncPreferences.pending = true;
    _recoveryFailure = null;
  }

  void _restoreRecoveredUploadConfiguration(_SyncCompletion completion) {
    if (!completion.recoveredUpload ||
        completion.recoveredConfigurationState == _lastCommitState) {
      return;
    }
    final operation = completion.operation;
    if (_lastCommitState == DataSyncCommitState.applied) {
      _syncPreferences.applyDraft(
        operation.connection,
        operation.excludedFields,
      );
      _syncPreferences.setSchedule(
        DataSyncMode.values.byName(operation.mode),
        operation.intervalMinutes,
      );
      completion.settingsPending = true;
      completion.configurationPending = false;
      completion.restoreConfiguration = null;
      completion.preserveLastAttempt = false;
      completion.recoveredConfigurationState = _lastCommitState;
    } else if (_lastCommitState == DataSyncCommitState.notApplied) {
      completion.recoveredConfigurationState = _lastCommitState;
      if (operation.configurationChange) {
        completion.configurationPending = true;
        completion.preserveLastAttempt = true;
        completion.restoreConfiguration = () async {
          _syncPreferences.restore(operation.previousConfiguration!);
          _syncPreferences.pending = true;
          await _persistConfiguration();
        };
      }
    }
  }

  void _publishImported(void Function() publish) {
    final previous = _publishingImported;
    _publishingImported = true;
    try {
      publish();
    } finally {
      _publishingImported = previous;
    }
  }

  DataSyncFailure? _recoveryGuard() {
    if (_useV117WebDav) return null;
    if (_recoveryFailure case final failure?) {
      if (_completion?.resume == null) return failure;
      _recoveryFailure = null;
    }
    final raw = _syncPreferences.pendingOperation;
    if (raw == null) return null;
    try {
      final operation = DataSyncOperation.fromJson(raw);
      if (operation.id == _ownedOperation?.id) return null;
      _recoveryFailure = DataSyncFailure(
        commitState: DataSyncCommitState.recoveryRequired,
        recoveryPath: operation.recoveryPath,
        failures: [
          (
            stage: 'recover sync operation',
            error: StateError(
              'Unfinished sync operation ${operation.id} requires recovery',
            ),
            stack: StackTrace.current,
          ),
        ],
      );
    } catch (error, stack) {
      _recoveryFailure = DataSyncFailure(
        commitState: DataSyncCommitState.recoveryRequired,
        failures: [(stage: 'read sync operation', error: error, stack: stack)],
      );
    }
    _lastError = _recoveryFailure!.message;
    return _recoveryFailure;
  }
}
