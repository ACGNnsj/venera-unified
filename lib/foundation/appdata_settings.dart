part of 'appdata.dart';

/// Immutable recovery image owned by one application-data import.
class AppdataImportCheckpoint {
  const AppdataImportCheckpoint._(this.json);
  final String json;
}

typedef AppdataWriteDiagnostic = ({
  String path,
  Object error,
  StackTrace stack,
});

/// Both metadata files have finished, and each failed write remains observable.
class AppdataWriteFailure implements Exception {
  AppdataWriteFailure(Iterable<AppdataWriteDiagnostic> failures)
    : failures = List.unmodifiable(failures);
  final List<AppdataWriteDiagnostic> failures;

  @override
  String toString() =>
      failures.map((failure) => '${failure.path}: ${failure.error}').join('; ');
}

final appdata = Appdata._create();

class Settings with ChangeNotifier implements ReaderPreferenceSettings {
  int _batchDepth = 0;
  bool _notificationPending = false;
  @override
  void notifyListeners() {
    if (_batchDepth > 0) {
      _notificationPending = true;
    } else {
      AppDataOperations.instance.publish(super.notifyListeners);
    }
  }

  void _restoreImportData(Map<String, dynamic> values) {
    _data
      ..clear()
      ..addAll(values);
    notifyListeners();
  }

  Settings._create();

  final _data = <String, dynamic>{
    ...ReaderPreferences.storageDefaults,
    ...applicationPreferenceDefaults,
    'searchShortcuts': [],
    'comicLayoutDetections': <String, dynamic>{},
    // Continuous (top to bottom): cut landscape pages into stacked halves.
    'splitWidePages': 'off', // off, rightFirst, leftFirst
    'enableLongPressToZoom': true,
    'webdav': [], // empty means not configured
    'webdavProxyEnabled': true,
    'backupWebdav': [], // empty means not configured
    'backupWebdavPath': '/venera_backup/',
    'backupWebdavSyncEnabled': false,
    'webdavComicLibrary': [], // empty means not configured
    'webdavComicLibraryPath': '/venera_comics/',
    'webdavComicLibraryAutoSync': true,
    'webdavComicLibrarySyncIntervalMinutes': 360,
    "disableSyncFields": "", // "field1, field2, ..."
    'dataVersion': 0,
    'comicSourceListUrl': "",
    'comicSourceRepositories': <Map<String, dynamic>>[],
    'comicSourceOrigins': <String, dynamic>{},
    'comicSourceRepositoriesMigrated': false,
    'comicSourceSelfhostMigrated': false,
    'comicSpecificSettings': <String, Map<String, dynamic>>{},
    'sourcePreloadImageCounts': <String, int>{},
    'sourceImageAutoRetry': <String, bool>{},
    'deviceSpecificSettings': <String, Map<String, dynamic>>{},
    'deviceId': '',
    // Launcher icon preset id (see LauncherIconPreset): the alias enabled on
    // this device's system must not propagate to another device.
    'appLauncherIcon': 'default',
    'imageTranslationAcceleration': 'auto',
  };

  /// Legacy heterogeneous settings bridge; typed consumers use preference snapshots.
  @override
  dynamic operator [](String key) {
    if (key == 'longPressAction') return _longPressAction(_data) ?? 'zoom';
    return _data[key];
  }

  @override
  void operator []=(String key, dynamic value) {
    _data[key] = value;
    if (key != "dataVersion") {
      notifyListeners();
    }
  }

  void setEnabledComicSpecificSettings(
    String comicId,
    String sourceKey,
    bool enabled,
  ) {
    // Freeze the legacy mode's current meaning before changing the switch for
    // other options. Toggling brightness/gesture overrides must not change mode.
    final values = _scopeRecord('comicSpecificSettings', '$comicId@$sourceKey');
    if (values is Map &&
        values.containsKey('readerMode') &&
        !values.containsKey('readerModeOverride')) {
      setComicReaderModeOverride(
        comicId,
        sourceKey,
        comicReaderModeOverride(comicId, sourceKey),
      );
    }
    setReaderSetting(comicId, sourceKey, "enabled", enabled);
  }

  bool isComicSpecificSettingsEnabled(String? comicId, String? sourceKey) {
    if (comicId == null || sourceKey == null) {
      return false;
    }
    return _scopeRecord(
          'comicSpecificSettings',
          '$comicId@$sourceKey',
        )?['enabled'] ==
        true;
  }

  bool get tvLowMemoryEnabled =>
      AppProfile.current.isTv &&
      TvReaderPolicy.lowMemory.normalize(_data[TvReaderPolicy.lowMemory.key]);

  ReaderSettings get globalReaderSettings =>
      ReaderSettings.resolve(global: _data, tvLowMemory: tvLowMemoryEnabled);

  /// Resolve an immutable snapshot without changing stored settings or scopes.
  ReaderSettings readerSettings(String comicId, String sourceKey) {
    Map? record(Object? container, String key) {
      final value = container is Map ? container[key] : null;
      return value is Map ? value : null;
    }

    final deviceId = _data['deviceId'];
    return ReaderSettings.resolve(
      global: _data,
      device: deviceId is String && deviceId.isNotEmpty
          ? record(_data['deviceSpecificSettings'], deviceId)
          : null,
      comic: record(_data['comicSpecificSettings'], '$comicId@$sourceKey'),
      sourcePreloadCount: sourcePreloadCount(sourceKey),
      layout: comicLayout(comicId, sourceKey),
      tvLowMemory: tvLowMemoryEnabled,
    );
  }

  @override
  dynamic getReaderSetting(String comicId, String sourceKey, String key) {
    if (key == 'readerMode') return resolveReaderMode(comicId, sourceKey);
    if (key == 'longPressAction' &&
        isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      final action = _longPressAction(
        _scopeRecord('comicSpecificSettings', '$comicId@$sourceKey'),
      );
      return action ?? getDeviceReaderSetting(key);
    }
    if (isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      var comicValue = _scopeRecord(
        'comicSpecificSettings',
        '$comicId@$sourceKey',
      )?[key];
      if (comicValue != null) {
        return comicValue;
      }
    }
    if (key == ReaderPreferences.preloadImageCount.key) {
      return sourcePreloadCount(sourceKey) ?? getDeviceReaderSetting(key);
    }
    return getDeviceReaderSetting(key);
  }

  int? sourcePreloadCount(String sourceKey) {
    if (sourceKey.isEmpty || sourceKey == 'local') return null;
    final counts = _data['sourcePreloadImageCounts'];
    final value = counts is Map ? counts[sourceKey] : null;
    if (value is! num || !value.isFinite) return null;
    return ReaderPreferences.preloadImageCount.normalize(value).toInt();
  }

  void setSourcePreloadCount(String sourceKey, int? count) {
    if (sourceKey.isEmpty || sourceKey == 'local') return;
    final counts = _copyScopeContainer('sourcePreloadImageCounts');
    if (count == null) {
      counts.remove(sourceKey);
    } else {
      counts[sourceKey] = ReaderPreferences.preloadImageCount
          .normalize(count)
          .toInt();
    }
    this['sourcePreloadImageCounts'] = counts;
  }

  bool sourceImageAutoRetry(String sourceKey) {
    if (sourceKey.isEmpty || sourceKey == 'local') return true;
    final values = _data['sourceImageAutoRetry'];
    return values is! Map || values[sourceKey] != false;
  }

  void setSourceImageAutoRetry(String sourceKey, bool enabled) {
    if (sourceKey.isEmpty || sourceKey == 'local') return;
    final values = _copyScopeContainer('sourceImageAutoRetry');
    if (enabled) {
      values.remove(sourceKey);
    } else {
      values[sourceKey] = false;
    }
    this['sourceImageAutoRetry'] = values;
  }

  /// A mode override is independent of the switch for other comic settings.
  /// Legacy per-comic modes remain effective until explicitly changed.
  String? comicReaderModeOverride(String comicId, String sourceKey) {
    final values = _scopeRecord('comicSpecificSettings', '$comicId@$sourceKey');
    if (values is! Map) return null;
    if (values.containsKey('readerModeOverride')) {
      final mode = values['readerModeOverride'];
      return mode is String && mode != 'default' ? mode : null;
    }
    if (isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      final mode = values['readerMode'];
      return mode is String ? mode : null;
    }
    return null;
  }

  void setComicReaderModeOverride(
    String comicId,
    String sourceKey,
    String? mode,
  ) {
    setReaderSetting(
      comicId,
      sourceKey,
      'readerModeOverride',
      mode ?? 'default',
    );
  }

  ComicLayout comicLayout(String comicId, String sourceKey) {
    final record = _scopeRecord('comicLayoutDetections', '$comicId@$sourceKey');
    if (record is! Map || record['version'] != ComicLayoutDetection.version) {
      return ComicLayout.unknown;
    }
    return ComicLayout.fromKey(record['layout']);
  }

  void setComicLayout(
    String comicId,
    String sourceKey,
    ComicLayoutDetection detection,
  ) {
    final records = _copyScopeContainer('comicLayoutDetections');
    records['$comicId@$sourceKey'] = {
      'layout': detection.layout.name,
      'samples': detection.sampleCount,
      'version': ComicLayoutDetection.version,
    };
    _data['comicLayoutDetections'] = records;
    notifyListeners();
  }

  String resolveReaderMode(String comicId, String sourceKey) =>
      readerSettings(comicId, sourceKey).readerMode;

  @override
  void setActiveReaderSetting(
    String? comicId,
    String? sourceKey,
    String key,
    dynamic value,
  ) {
    if (isComicSpecificSettingsEnabled(comicId, sourceKey)) {
      setReaderSetting(comicId!, sourceKey!, key, value);
    } else if (isDeviceSpecificSettingsEnabled()) {
      setDeviceReaderSetting(key, value);
    } else {
      this[key] = value;
    }
  }

  @override
  void setReaderSetting(
    String comicId,
    String sourceKey,
    String key,
    dynamic value,
  ) {
    _writeScopeValue(
      'comicSpecificSettings',
      '$comicId@$sourceKey',
      key,
      value,
    );
  }

  void resetComicReaderSettings(String key) {
    final records = _copyScopeContainer('comicSpecificSettings')..remove(key);
    _data['comicSpecificSettings'] = records;
    notifyListeners();
  }

  void setEnabledDeviceSpecificSettings(bool enabled) {
    setDeviceReaderSetting("enabled", enabled);
  }

  bool isDeviceSpecificSettingsEnabled() {
    final deviceId = _data['deviceId'];
    if (deviceId is! String || deviceId.isEmpty) {
      return false;
    }
    return _scopeRecord('deviceSpecificSettings', deviceId)?['enabled'] == true;
  }

  static String? _longPressAction(dynamic values) {
    if (values is! Map) return null;
    final action = values['longPressAction'];
    if (const ['zoom', 'menu', 'autoReading', 'none'].contains(action)) {
      return action;
    }
    final legacy = values['enableLongPressToZoom'];
    return legacy is bool ? (legacy ? 'zoom' : 'none') : null;
  }

  @override
  dynamic getDeviceReaderSetting(String key) {
    if (key == 'longPressAction') {
      if (isDeviceSpecificSettingsEnabled()) {
        final action = _longPressAction(
          _scopeRecord('deviceSpecificSettings', _data['deviceId'] as String),
        );
        if (action != null) return action;
      }
      return this[key];
    }
    if (!isDeviceSpecificSettingsEnabled()) {
      return _data[key];
    }
    var deviceId = _data['deviceId'] as String;
    return _scopeRecord('deviceSpecificSettings', deviceId)?[key] ?? _data[key];
  }

  @override
  void setDeviceReaderSetting(String key, dynamic value) {
    var deviceId = _getOrCreateDeviceId();
    _writeScopeValue('deviceSpecificSettings', deviceId, key, value);
  }

  void resetDeviceReaderSettings() {
    final deviceId = _data['deviceId'];
    if (deviceId is! String || deviceId.isEmpty) {
      return;
    }
    final records = _copyScopeContainer('deviceSpecificSettings')
      ..remove(deviceId);
    _data['deviceSpecificSettings'] = records;
    notifyListeners();
  }

  String _getOrCreateDeviceId() {
    final deviceId = _data['deviceId'];
    if (deviceId is String && deviceId.isNotEmpty) {
      return deviceId;
    }
    var id = const Uuid().v4();
    _data['deviceId'] = id;
    return id;
  }

  Map? _scopeRecord(String container, String identity) {
    final records = _data[container];
    final record = records is Map ? records[identity] : null;
    return record is Map ? record : null;
  }

  Map<String, dynamic> _copyScopeContainer(String container) =>
      _copyStringKeys(_data[container]);

  static Map<String, dynamic> _copyStringKeys(Object? value) => {
    if (value is Map)
      for (final entry in value.entries)
        if (entry.key is String) entry.key as String: entry.value,
  };

  /// Explicit edits repair only their selected record. Reads never normalize
  /// storage, and unrelated or future records survive an edit and JSON export.
  void _writeScopeValue(
    String container,
    String identity,
    String key,
    Object? value,
  ) {
    final records = _copyScopeContainer(container);
    records[identity] = _copyStringKeys(records[identity])..[key] = value;
    _data[container] = records;
    notifyListeners();
  }

  @override
  String toString() {
    return _data.toString();
  }
}
