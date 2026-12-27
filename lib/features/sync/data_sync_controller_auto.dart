part of 'data_sync_controller.dart';

extension DataSyncControllerAuto on DataSyncController {
  Future<void> _checkAutomaticContent() async {
    _checkingContent = true;
    final generation = _changeGeneration;
    final config = _syncPreferences.configuration;
    final connection = config.connection!;
    final values = [connection.url, connection.user, connection.password];
    try {
      final state = await _trackRecoveryIo(
        'compare synchronized content',
        () => _content!.inspect(values, config.excludedFields),
      );
      if (_disposed ||
          !_started ||
          !isEnabled ||
          _exitHeld ||
          _configuring ||
          _activeTask != null ||
          _pendingTask != null) {
        return;
      }
      final current = _syncPreferences.configuration;
      final endpoint = current.connection;
      if (endpoint == null ||
          !listEquals(values, [
            endpoint.url,
            endpoint.user,
            endpoint.password,
          ]) ||
          current.excludedFields != config.excludedFields ||
          current.mode != config.mode) {
        return;
      }
      if (state == DataSyncContentState.unknown) {
        throw const DataSyncBaselineUnavailable();
      }
      _syncPreferences.pending =
          state == DataSyncContentState.changed ||
          _changeGeneration != generation;
      // The synchronous _startTask call takes over admission immediately. Its
      // completion may schedule another check for edits made during transfer.
      _checkingContent = false;
      unawaited(
        _startTask(
          hasPendingChanges ? _DataSyncTask.upload : _DataSyncTask.download,

          automatic: true,
        ),
      );
    } catch (error, stack) {
      Log.error('Data Sync content', error, stack);
      if (!_disposed) {
        _lastError = error.toString();
        _notify();
      }
    } finally {
      _checkingContent = false;
    }
  }
}
