part of 'source.dart';

extension _SourceDataWrites on ComicSource {
  Future<void> _commitStagedData(
    String path,
    void Function(String path, String key, String contents)? beforeWrite,
  ) async {
    final previousCleanup = List<SourceMutationError>.of(_dataCleanupFailures);
    var applied = _stagedDataApplied;
    final failures = <SourceMutationError>[];
    String? recoveryPath;
    while (_stagedSave) {
      final revision = _stagedRevision;
      final contents = _stagedContents!;
      var written = false;
      try {
        beforeWrite?.call(path, key, contents);
        await _dataStorage.write(path, key, contents);
        written = true;
      } catch (error, stack) {
        if (error is SourceMutationFailure) {
          written = error.state == SourceMutationState.applied;
          failures.add((
            stage: 'commit source data snapshot',
            error: error,
            stack: stack,
          ));
          recoveryPath ??= error.recoveryPath;
          if (error.recoveryPath != null) {
            _dataCleanupFailures.add((
              stage: 'clean source data',
              error: error,
              stack: stack,
            ));
          }
        } else {
          failures.add((
            stage: 'commit source data',
            error: error,
            stack: stack,
          ));
        }
        if (!written) {
          // Once any snapshot reached disk, the manager must keep this source.
          // End staging so ordinary saves can retry the latest in-memory data;
          // retain the exact pending snapshot for an explicit commit retry too.
          if (applied) {
            _stagingData = false;
            final failure = SourceMutationFailure(
              state: SourceMutationState.applied,
              failures: failures,
              recoveryPath: recoveryPath,
            );
            _saveFailure = (error: failure, stack: stack);
            Error.throwWithStackTrace(failure, stack);
          }
          if (failures.length == 1 && error is! SourceMutationFailure) {
            Error.throwWithStackTrace(error, stack);
          }
          throw SourceMutationFailure(
            state: SourceMutationState.recoveryRequired,
            failures: failures,
            recoveryPath: recoveryPath,
          );
        }
      }
      applied = true;
      _stagedDataApplied = true;
      _saveFailure = null;
      _dataPublicationPending = true;
      _dataRevision++;
      // A callback can accept another snapshot during write or cleanup. Only
      // acknowledge the snapshot we wrote; drain later ones before closing.
      if (revision == _stagedRevision) {
        _stagedSave = false;
        _stagedContents = null;
      }
    }
    // No await between the final revision check and closing the staging window.
    _stagingData = false;
    await _retryDataCleanup(previousCleanup);
    if (failures.isNotEmpty) {
      throw SourceMutationFailure(
        state: SourceMutationState.applied,
        failures: failures,
        recoveryPath: recoveryPath,
      );
    }
  }

  Future<void> _enqueueNotification(int revision) {
    final result = _notificationTail.then((_) async {
      try {
        await _publishSourceDataSaved();
        if (revision == _dataRevision) _dataPublicationPending = false;
      } catch (error, stack) {
        throw SourceMutationFailure(
          state: SourceMutationState.applied,
          failures: [
            (stage: 'publish source data', error: error, stack: stack),
          ],
        );
      }
    });
    _notificationTail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _publishFileWrite(Future<int?> writing) async {
    int? revision;
    try {
      revision = await writing;
    } on SourceMutationFailure catch (error, stack) {
      if (error.state != SourceMutationState.applied) rethrow;
      try {
        await publishDataWrites();
      } catch (publication, publicationStack) {
        throw SourceMutationFailure(
          state: SourceMutationState.applied,
          failures: [
            ...error.failures,
            (
              stage: 'publish source data',
              error: publication,
              stack: publicationStack,
            ),
          ],
          recoveryPath: error.recoveryPath,
        );
      }
      Error.throwWithStackTrace(error, stack);
    }
    if (revision != null) await _enqueueNotification(revision);
  }

  Future<void> _trackSave(Future<void> result) {
    late final Future<void> settled;
    settled = result
        .then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            Log.error('ComicSource data', '$name: $error', stack);
          },
        )
        .whenComplete(() => _acceptedSaves.remove(settled));
    _acceptedSaves.add(settled);
    return result;
  }

  Future<int> _enqueueFileWrite(String path, String contents) {
    final result = _fileTail.then((_) async {
      final previousCleanup = List<SourceMutationError>.of(
        _dataCleanupFailures,
      );
      try {
        await _dataStorage.write(path, key, contents);
        _stagedSave = false;
        _stagedContents = null;
        _saveFailure = null;
        _dataPublicationPending = true;
        await _retryDataCleanup(previousCleanup);
        return ++_dataRevision;
      } catch (error, stack) {
        if (error is SourceMutationFailure) {
          if (error.recoveryPath != null) {
            _dataCleanupFailures.add((
              stage: 'clean source data',
              error: error,
              stack: stack,
            ));
          }
          if (error.state == SourceMutationState.applied) {
            _stagedSave = false;
            _stagedContents = null;
            _dataPublicationPending = true;
            _dataRevision++;
          }
        }
        _saveFailure = (error: error, stack: stack);
        rethrow;
      }
    });
    _fileTail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<List<SourceMutationError>> _retryDataCleanup([
    List<SourceMutationError>? pending,
  ]) async {
    final failures = <SourceMutationError>[];
    for (final failure in pending ?? List.of(_dataCleanupFailures)) {
      final error = failure.error;
      if (error is! SourceDataWriteFailure) {
        // Adapters without an ownership receipt cannot be cleared by guessing
        // a directory from their diagnostic path.
        failures.add(failure);
        continue;
      }
      try {
        await _dataStorage.retryCleanup(error.cleanup);
        if (!error.cleanupResolvesFailure) {
          failures.add(failure);
          continue;
        }
        _dataCleanupFailures.remove(failure);
        if (error.state == SourceMutationState.applied &&
            identical(_saveFailure?.error, error)) {
          _saveFailure = null;
        }
      } catch (retry, stack) {
        failures.addAll([
          failure,
          (stage: 'retry source data cleanup', error: retry, stack: stack),
        ]);
      }
    }
    return failures;
  }

  Future<void> _closeDataWrites() async {
    while (_acceptedSaves.isNotEmpty) {
      await Future.wait(_acceptedSaves.toList());
    }
    final failures = _dataCleanupFailures.isEmpty
        ? <SourceMutationError>[]
        : await AppDataOperations.instance.access(() => _retryDataCleanup());
    try {
      await publishDataWrites();
    } catch (error, stack) {
      failures.add((
        stage: 'finish source data publication',
        error: error,
        stack: stack,
      ));
    }
    final failure = _saveFailure;
    if (failure != null) {
      failures.add((
        stage: 'finish source data writes',
        error: failure.error,
        stack: failure.stack,
      ));
    }
    if (failures.length == 1) {
      Error.throwWithStackTrace(failures.single.error, failures.single.stack);
    }
    if (failures.isNotEmpty) {
      throw SourceMutationFailure(
        state: SourceMutationState.applied,
        failures: failures,
      );
    }
  }
}
