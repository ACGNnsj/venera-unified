part of 'data_sync_controller.dart';

extension _DataSyncControllerTasks on DataSyncController {
  Future<Res<bool>> _schedulePendingTask(
    _DataSyncTask task, {
    bool force = false,
  }) {
    if (_pendingTask != null) {
      if (_pendingTaskType == task && force) {
        _pendingTaskForce = true;
        return _pendingTask!;
      }
      return Future.value(const Res(true));
    }
    var activeTask = _activeTask!;
    _pendingTaskType = task;
    _pendingTaskForce = force;
    var pendingTask = activeTask.then(
      (_) {
        final effectiveForce = _pendingTaskForce;
        _pendingTask = null;
        _pendingTaskType = null;
        _pendingTaskForce = false;
        return _startTask(task, force: effectiveForce);
      },
      onError: (_) {
        final effectiveForce = _pendingTaskForce;
        _pendingTask = null;
        _pendingTaskType = null;
        _pendingTaskForce = false;
        return _startTask(task, force: effectiveForce);
      },
    );
    _pendingTask = pendingTask;
    return pendingTask;
  }

  Future<Res<bool>> _startTask(
    _DataSyncTask task, {
    bool force = false,
    bool saveConfiguration = false,
    SyncPreferenceCheckpoint? previousConfiguration,
    bool automatic = false,
  }) {
    if (_disposed) {
      return Future.value(const Res.error('Sync service is disposed'));
    }
    if (_exitTransfersCancelled) {
      return Future.value(const Res.error('Sync service is preparing to exit'));
    }
    if (_recoveryGuard() case final failure?) {
      return Future.value(Res.failure(failure));
    }
    late Future<Res<bool>> activeTask;
    var taskSucceeded = false;
    activeTask =
        _runTask(
              task,
              force: force,
              saveConfiguration: saveConfiguration,
              previousConfiguration: previousConfiguration,
              automatic: automatic,
            )
            .then((result) {
              taskSucceeded = !result.error;
              return result;
            })
            .whenComplete(() {
              if (identical(_activeTask, activeTask)) {
                _activeTask = null;
                if (currentMode == DataSyncMode.scheduled &&
                    _pendingTask == null) {
                  checkForAutomaticSync();
                } else if (_started &&
                    !_disposed &&
                    !_configuring &&
                    !_exitHeld &&
                    currentMode == DataSyncMode.realtime &&
                    _pendingTask == null &&
                    _completion == null &&
                    taskSucceeded &&
                    _lastCommitState == DataSyncCommitState.applied &&
                    hasPendingChanges) {
                  // A queued local edit may have joined the old receipt retry.
                  // Its new generation still needs an upload of its own.
                  if (_content == null && !_useV117WebDav) {
                    unawaited(uploadData());
                  } else {
                    checkForAutomaticSync(startup: true);
                  }
                }
              }
            });
    _activeTask = activeTask;
    return activeTask;
  }

  Future<Res<bool>> _runTask(
    _DataSyncTask task, {
    bool force = false,
    required bool saveConfiguration,
    SyncPreferenceCheckpoint? previousConfiguration,
    required bool automatic,
  }) async {
    if (_useV117WebDav) {
      return _runV117Task(
        task,
        force: force,
        saveConfiguration: saveConfiguration,
        automatic: automatic,
      );
    }
    Future<Res<bool>> run() => task == _DataSyncTask.upload
        ? _uploadNow()
        : _downloadNow(force: force);
    final pending = _completion;
    final effectiveTask = pending == null
        ? task
        : pending.operation.direction == DataSyncDirection.upload
        ? _DataSyncTask.upload
        : _DataSyncTask.download;
    _activeTaskType = effectiveTask;
    _isUploading = effectiveTask == _DataSyncTask.upload;
    _isDownloading = effectiveTask == _DataSyncTask.download;
    _lastError = null;
    _lastCommitState =
        pending?.operation.commitState ?? DataSyncCommitState.notApplied;
    _transferResume = null;
    try {
      _notify();
      _publishKeepAlive();
      if (_disposed) return const Res.error('Sync service is disposed');
      if (pending != null) {
        return await _finishCompletion(pending, retry: true);
      }
      if (!hasConfiguration) return await run();
      final config = _syncPreferences.configuration;
      final connection = config.connection!;
      final operation = DataSyncOperation(
        version: _content != null
            ? 4
            : task == _DataSyncTask.upload && _uploadRecovery != null
            ? 3
            : 2,
        id: const Uuid().v4(),
        direction: task == _DataSyncTask.upload
            ? DataSyncDirection.upload
            : DataSyncDirection.download,
        connection: [connection.url, connection.user, connection.password],
        excludedFields: config.excludedFields,
        mode: config.mode.name,
        intervalMinutes: config.intervalMinutes,
        generation: _changeGeneration,
        pendingBefore: hasPendingChanges,
        commitState: DataSyncCommitState.notApplied,
        followUpComplete: false,
        configurationChange: saveConfiguration,
        previousConfiguration: previousConfiguration,
      );
      if (_exitTransfersCancelled) {
        return const Res.error('Sync service is preparing to exit');
      }
      if (_content != null) {
        await _trackRecoveryIo(
          'prepare synchronized content',
          () => _content.prepare(operation, automatic: automatic),
        );
        if (_exitTransfersCancelled) {
          await _trackRecoveryIo(
            'acknowledge cancelled synchronized content',
            () => _content.acknowledge(operation.id),
          );
          return const Res.error('Sync service is preparing to exit');
        }
      }
      _ownedOperation = operation;
      _syncPreferences.pendingOperation = operation.toJson();
      _syncPreferences.lastAttempt = _now.millisecondsSinceEpoch;
      try {
        // No remote write or local import can begin before the intent settles.
        final saving = _persistState();
        if (saving is Future<void>) await saving;
      } catch (_) {
        // This process knows no transfer began. A possibly written marker on
        // disk remains conservative after restart; an in-process retry is safe.
        _ownedOperation = null;
        _syncPreferences.pendingOperation = null;
        rethrow;
      }
      final result = _disposed
          ? const Res<bool>.error('Sync service is disposed')
          : _exitTransfersCancelled
          ? const Res<bool>.error('Sync service is preparing to exit')
          : await run();
      final completion = _completion = _SyncCompletion(
        operation: operation.copyWith(
          commitState: _lastCommitState,
          followUpComplete: _transferResume == null,
          recoveryPath: result.failure is DataSyncFailure
              ? (result.failure as DataSyncFailure).recoveryPath
              : null,
        ),
        result: result,
        settingsPending:
            saveConfiguration &&
            (result.success ||
                _lastCommitState != DataSyncCommitState.notApplied),
        resume: _transferResume,
      );
      completion.configurationPending =
          saveConfiguration &&
          result.error &&
          _lastCommitState == DataSyncCommitState.notApplied;
      completion.recoveredUpload =
          operation.version >= 3 &&
          operation.direction == DataSyncDirection.upload &&
          _transferResume != null;
      return await _finishCompletion(completion, retry: false);
    } catch (error, stack) {
      Log.error(_taskLogTag(effectiveTask), error, stack);
      final result = Res<bool>.fromException(error, stack);
      _lastError = result.errorMessage;
      return result;
    } finally {
      _activeTaskType = null;
      _isUploading = false;
      _isDownloading = false;
      _publishKeepAlive();
      if (!_disposed) _notify();
    }
  }

  /// Stable SDK transfers never replay the RC operation or recovery journals.
  Future<Res<bool>> _runV117Task(
    _DataSyncTask task, {
    required bool force,
    required bool automatic,
    required bool saveConfiguration,
  }) async {
    _activeTaskType = task;
    _phase = SyncPhase.checking;
    _conflict = null;
    _lastError = null;
    _lastCommitState = DataSyncCommitState.notApplied;
    final generation = _changeGeneration;
    final scope = RequestScope();
    _transferScope = scope;
    try {
      if (hasConfiguration && !_configuring) {
        _syncPreferences.lastAttempt = _now.millisecondsSinceEpoch;
        await Future<void>.sync(_persistState);
      }
      scope.check();
      _notify();
      _publishKeepAlive();
      final connection = _validateConfig();
      if (connection == null ||
          !connection.isValid ||
          _dataTransfer is! V117WebDavDataSyncTransfer) {
        final result = task == _DataSyncTask.upload
            ? await _uploadNow()
            : await _downloadNow(force: force);
        if (result.error) return result;
      } else {
        final transfer = _dataTransfer as V117WebDavDataSyncTransfer;
        final snapshot = await transfer.synchronize(
          connection,
          scope: scope,
          intent: automatic
              ? SnapshotIntent.automatic
              : task == _DataSyncTask.upload
              ? SnapshotIntent.upload
              : force
              ? SnapshotIntent.restore
              : SnapshotIntent.downloadNewer,
          previous: _syncPreferences.snapshot,
          exclusions: _syncPreferences.configuration.excludedFields,
          checkLocal: () {
            if (_changeGeneration != generation) throw SyncConflict.localEdit;
          },
          publishImported: _publishImported,
          onPhase: (phase) {
            _phase = phase;
            _isUploading = phase == SyncPhase.uploading;
            _isDownloading = phase == SyncPhase.downloading;
            _publishKeepAlive();
            if (!_disposed) _notify();
          },
        );
        if (snapshot != null) {
          _syncPreferences.snapshot = snapshot.toJson();
          _lastCommitState = DataSyncCommitState.applied;
        }
      }
      if (hasConfiguration &&
          generation == _changeGeneration &&
          _lastCommitState == DataSyncCommitState.applied) {
        _syncPreferences.pending = false;
      }
      if (saveConfiguration) {
        await _persistConfiguration();
      } else if (hasConfiguration && !_configuring && !_disposed) {
        _syncPreferences.lastAttempt = _now.millisecondsSinceEpoch;
        await Future<void>.sync(_persistState);
      }
      return const Res(true);
    } catch (error, stack) {
      _phase = null;
      _captureTransferFailure(error);
      if (error is SnapshotPreservationFailure) {
        // The upload was verified and confirmed before client cleanup
        // failed; keep that baseline so the next check does not conflict.
        _syncPreferences.snapshot = error.snapshot.toJson();
        _lastCommitState = DataSyncCommitState.applied;
        if (hasConfiguration && generation == _changeGeneration) {
          _syncPreferences.pending = false;
        }
        if (hasConfiguration && !_configuring && !_disposed) {
          try {
            await Future<void>.sync(_persistState);
          } catch (_) {
            // The in-memory baseline is kept; persistence retries next sync.
          }
        }
      }
      if (error is SyncConflict) _conflict = error;
      Log.error(_taskLogTag(task), error, stack);
      final result = Res<bool>.fromException(error, stack);
      _lastError = result.errorMessage;
      return result;
    } finally {
      if (identical(_transferScope, scope)) _transferScope = null;
      scope.dispose();
      if (_phase != SyncPhase.current) _phase = null;
      _activeTaskType = null;
      _isUploading = false;
      _isDownloading = false;
      _publishKeepAlive();
      if (!_disposed) _notify();
    }
  }

  Future<Res<bool>> _finishCompletion(
    _SyncCompletion completion, {
    required bool retry,
    bool retainOriginalFailure = true,
  }) async {
    final failures = <DataSyncDiagnostic>[];
    if (completion.markerCleared) {
      return _acknowledgeCompletion(completion, failures);
    }
    Res<bool>? original;
    if (!retry) {
      original = completion.result;
      _appendFailure(failures, 'transfer', original);
    } else if (completion.resume case final resume?) {
      final scope = RequestScope();
      _transferScope = scope;
      try {
        _lastCommitState = await resume(scope);
        completion.resume = null;
      } catch (error, stack) {
        if (error is DataSyncFailure) {
          _lastCommitState = error.commitState;
          if (error is DataSyncTransferFailure && error.resume != null) {
            completion.resume = error.resume;
          }
        }
        _appendDiagnostic(failures, 'finish transfer', error, stack);
      } finally {
        if (identical(_transferScope, scope)) _transferScope = null;
        scope.dispose();
      }
    }
    if (retry &&
        retainOriginalFailure &&
        _lastCommitState == DataSyncCommitState.notApplied) {
      // Finishing cleanup does not turn a failed transfer into a successful one.
      original = completion.result;
      _appendFailure(failures, 'transfer', original);
    }
    _restoreRecoveredUploadConfiguration(completion);
    if (completion.restoreConfiguration case final restore? when retry) {
      try {
        await restore();
        completion.restoreConfiguration = null;
        completion.configurationPending = false;
      } catch (error, stack) {
        _appendDiagnostic(failures, 'restore configuration', error, stack);
      }
    }
    if (_lastCommitState == DataSyncCommitState.applied) {
      _syncPreferences.pending =
          completion.preservePending ||
          _changeGeneration != completion.operation.generation;
    }
    completion.operation = completion.operation.copyWith(
      commitState: _lastCommitState,
      followUpComplete:
          completion.resume == null &&
          _lastCommitState != DataSyncCommitState.recoveryRequired,
    );
    _ownedOperation = completion.operation;
    _syncPreferences.pendingOperation = completion.operation.toJson();
    if (!completion.preserveLastAttempt) {
      _syncPreferences.lastAttempt = _now.millisecondsSinceEpoch;
    }
    var saved = false;
    try {
      if (completion.settingsPending) {
        await _persistConfiguration(
          settingsSaved: () => completion.settingsPending = false,
        );
      } else {
        await Future<void>.sync(_persistState);
      }
      saved = true;
    } catch (error, stack) {
      _appendDiagnostic(failures, 'save sync receipt', error, stack);
    }
    if (_lastCommitState == DataSyncCommitState.recoveryRequired) {
      if (failures.isEmpty) {
        failures.add((
          stage: 'recover sync operation',
          error: StateError('Sync outcome requires recovery'),
          stack: StackTrace.current,
        ));
      }
      _recoveryFailure = completion.resume == null
          ? DataSyncFailure(
              commitState: _lastCommitState,
              failures: failures,
              recoveryPath: completion.operation.recoveryPath,
            )
          : null;
    } else if (saved &&
        completion.resume == null &&
        !completion.configurationPending &&
        completion.restoreConfiguration == null) {
      // Settings and the terminal receipt have settled while the marker was
      // present. Only now may the durable recovery evidence be removed.
      var resolved = false;
      try {
        await _resolveCompletionReceipt(completion);
        if (completion.operation.version >= 4) {
          final content =
              _content ??
              (throw StateError('Sync content recovery is unavailable'));
          final generation = _changeGeneration;
          final state = await _trackRecoveryIo(
            'confirm synchronized content',
            () => content.finish(completion.operation, _lastCommitState),
          );
          if (state != DataSyncContentState.unknown) {
            _syncPreferences.pending =
                state == DataSyncContentState.changed ||
                _changeGeneration != generation;
          }
        }
        resolved = true;
      } catch (error, stack) {
        _retainRecoveryIoFailure('read import receipt', error, stack);
        _appendDiagnostic(failures, 'read import receipt', error, stack);
      }
      if (resolved) {
        _syncPreferences.pendingOperation = null;
        try {
          await Future<void>.sync(_persistState);
          completion.markerCleared = true;
        } catch (error, stack) {
          _syncPreferences.pendingOperation = completion.operation.toJson();
          _appendDiagnostic(failures, 'clear sync receipt', error, stack);
        }
      }
    }
    if (completion.markerCleared) {
      await _acknowledgeCompletion(completion, failures);
    }
    final Res<bool> result;
    if (failures.isEmpty) {
      result = const Res(true);
    } else if (original != null &&
        original.error &&
        (original.failure is! DataSyncFailure ||
            (original.failure! as DataSyncFailure).commitState ==
                _lastCommitState) &&
        failures.length ==
            (original.failure is DataSyncFailure
                ? (original.failure as DataSyncFailure).failures.length
                : 1)) {
      result = original;
    } else {
      result = Res.failure(
        DataSyncFailure(
          commitState: _lastCommitState,
          failures: failures,
          recoveryPath: completion.operation.recoveryPath,
        ),
      );
    }
    _lastError = result.errorMessage;
    return result;
  }

  Future<void> _resolveCompletionReceipt(_SyncCompletion completion) async {
    if (completion.operation.direction == DataSyncDirection.upload &&
        completion.operation.version >= 3) {
      if (completion.receiptResolved) return;
      final state = await _trackRecoveryIo(
        'read upload receipt',
        () => _uploadRecovery!.readTerminalUploadReceipt(
          _operationEndpoint(completion.operation),
          completion.operation.id,
        ),
      );
      if (state == null || state != completion.operation.commitState) {
        throw StateError('Missing or inconsistent terminal upload receipt');
      }
      completion.receiptId = completion.operation.id;
      completion.receiptResolved = true;
      _recoveryIoFailure = null;
      return;
    }
    final recovery = _importRecovery;
    if (completion.receiptResolved ||
        recovery == null ||
        completion.operation.direction != DataSyncDirection.download) {
      return;
    }
    final matches = (await _readImportReceipts())
        .where((receipt) => receipt.syncOperationId == completion.operation.id)
        .toList();
    if (matches.length > 1 ||
        (matches.isEmpty &&
            completion.operation.commitState == DataSyncCommitState.applied)) {
      throw StateError('Missing or ambiguous terminal import receipt');
    }
    if (matches.isNotEmpty) {
      final receipt = matches.single;
      if (receipt.commitState != completion.operation.commitState) {
        throw StateError('Import receipt disagrees with sync commit state');
      }
      if (receipt.commitState == DataSyncCommitState.applied &&
          !receipt.hasValidCommitTime) {
        throw StateError('Invalid applied import timestamp');
      }
      completion.receiptId = receipt.id;
    }
    completion.receiptResolved = true;
    _recoveryIoFailure = null;
  }

  Future<Res<bool>> _acknowledgeCompletion(
    _SyncCompletion completion,
    List<DataSyncDiagnostic> failures,
  ) async {
    try {
      final receiptId = completion.receiptId;
      if (receiptId != null) {
        if (completion.operation.direction == DataSyncDirection.upload) {
          await _trackRecoveryIo(
            'acknowledge upload receipt',
            () => _uploadRecovery!.acknowledgeUpload(receiptId),
          );
        } else {
          await _acknowledgeReceipt(receiptId);
        }
      }
      if (completion.operation.version >= 4) {
        final content =
            _content ??
            (throw StateError('Sync content recovery is unavailable'));
        await _trackRecoveryIo(
          'acknowledge synchronized content',
          () => content.acknowledge(completion.operation.id),
        );
      }
      _recoveryIoFailure = null;
      _completion = null;
      _ownedOperation = null;
    } catch (error, stack) {
      _retainRecoveryIoFailure('acknowledge import receipt', error, stack);
      _appendDiagnostic(failures, 'acknowledge import receipt', error, stack);
    }
    final result = failures.isEmpty
        ? const Res<bool>(true)
        : Res<bool>.failure(
            DataSyncFailure(
              commitState: completion.operation.commitState,
              failures: failures,
            ),
          );
    _lastError = result.errorMessage;
    return result;
  }

  String _taskLogTag(_DataSyncTask task) {
    return task == _DataSyncTask.upload ? 'Upload Data' : 'Data Sync';
  }

  /// Mirrors transfer activity to the generic keep-alive. This controller
  /// serializes transfers (single [_activeTaskType]), so the images/waiting
  /// flags stay false; they exist so future overlapping phases keep the
  /// shared notification up via [syncKeepAliveActive].
  void _publishKeepAlive() {
    final active = syncKeepAliveActive(
      uploading: _isUploading,
      downloading: _isDownloading,
      syncingImages: false,
      waiting: _phase == SyncPhase.checking && _activeTaskType != null,
    );
    if (active) {
      BackgroundKeepAlive.instance.update(
        BackgroundKeepAlive.tagSync,
        formatTaskStatus(
          title: 'Sync Data'.tl,
          detail: _isUploading
              ? 'Upload'.tl
              : _isDownloading
              ? 'Download'.tl
              : '',
        ),
      );
    } else {
      BackgroundKeepAlive.instance.remove(BackgroundKeepAlive.tagSync);
    }
  }

  Future<Res<bool>> _uploadNow() async {
    var config = _validateConfig();
    if (config == null) {
      _lastError = 'Invalid WebDAV configuration';
      return const Res.error('Invalid WebDAV configuration');
    }
    if (!config.isValid) {
      return const Res(true);
    }
    final scope = RequestScope();
    _transferScope = scope;
    try {
      await _dataTransfer.upload(
        config,
        excludeFields: _syncPreferences.configuration.excludedFields.isNotEmpty,
        scope: scope,
        syncOperationId: _ownedOperation?.id,
      );
      _lastCommitState = DataSyncCommitState.applied;
      Log.info("Upload Data", "Data uploaded successfully");
      return const Res(true);
    } catch (e, s) {
      _captureTransferFailure(e);
      Log.error("Upload Data", e, s);
      _lastError = e.toString();
      return Res.fromException(e, s);
    } finally {
      if (identical(_transferScope, scope)) _transferScope = null;
      scope.dispose();
    }
  }

  Future<Res<bool>> _downloadNow({bool force = false}) async {
    var config = _validateConfig();
    if (config == null) {
      _lastError = 'Invalid WebDAV configuration';
      return const Res.error('Invalid WebDAV configuration');
    }
    if (!config.isValid) {
      return const Res(true);
    }
    final scope = RequestScope();
    _transferScope = scope;
    try {
      final applied = await _dataTransfer.download(
        config,
        force: force,
        scope: scope,
        syncOperationId: _ownedOperation?.id,
        publishImported: _publishImported,
      );
      _lastCommitState = applied
          ? DataSyncCommitState.applied
          : DataSyncCommitState.notApplied;
      Log.info(
        "Data Sync",
        applied ? "Data downloaded successfully" : "No new data to download",
      );
      return const Res(true);
    } catch (e, s) {
      _captureTransferFailure(e);
      Log.error("Data Sync", e, s);
      _lastError = e.toString();
      return Res.fromException(e, s);
    } finally {
      if (identical(_transferScope, scope)) _transferScope = null;
      scope.dispose();
    }
  }

  void _captureTransferFailure(Object error) {
    if (error is DataSyncFailure) {
      _lastCommitState = error.commitState;
      if (error is DataSyncTransferFailure) _transferResume = error.resume;
    }
  }
}

void _appendDiagnostic(
  List<DataSyncDiagnostic> failures,
  String stage,
  Object error,
  StackTrace stack,
) {
  if (error is DataSyncFailure) {
    failures.addAll(error.failures);
  } else {
    failures.add((stage: stage, error: error, stack: stack));
  }
}

void _appendFailure(
  List<DataSyncDiagnostic> failures,
  String stage,
  Res<bool> result,
) {
  if (!result.error) return;
  final failure = result.failure;
  if (failure is DataSyncFailure) {
    failures.addAll(failure.failures);
  } else {
    failures.add((
      stage: stage,
      error: failure?.cause ?? StateError(result.errorMessage!),
      stack: failure?.stackTrace ?? StackTrace.current,
    ));
  }
}
