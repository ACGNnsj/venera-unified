import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:yaml/yaml.dart';

import 'harmonyos.dart';
import 'portable_storage.dart';

class _App {
  String version = "0.0.0";
  String buildVersion = "0.0.0";

  bool get isAndroid => Platform.isAndroid;

  bool get isIOS => Platform.isIOS;

  bool get isWindows => Platform.isWindows;

  bool get isLinux => Platform.isLinux;

  bool get isMacOS => Platform.isMacOS;

  /// HarmonyOS NEXT (OpenHarmony). The Flutter OHOS fork reports it through
  /// [Platform.operatingSystem]; none of the `Platform.is*` getters match.
  bool get isOhos => Platform.operatingSystem == 'ohos';

  bool get isHarmonyOS => HarmonyOS.isCurrent;

  bool get isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  bool get isMobile => Platform.isAndroid || Platform.isIOS || isHarmonyOS;

  // Whether the app has been initialized.
  // If current Isolate is main Isolate, this value is always true.
  bool isInitialized = false;

  late String dataPath;
  late String cachePath;
  PortableStorage? portableStorage;
  String? externalStoragePath;

  static const _windowsCompanyDirectory = 'com.github.cyrilpeng';
  static const _windowsProductDirectory = 'VeneraNext';
  static const _legacyWindowsDirectories = [
    ('CyrilPeng_venera-next', 'VeneraNext'),
    ('CyrilPeng_venera-next', 'venera'),
    ('com.github.wgh136', 'venera'),
    // This fork's own previous Windows identity (windows/runner/Runner.rc).
    ('io.github.venera.unified', 'Venera Unified'),
  ];

  Future<void> init() async {
    // Version, cache path and data path are independent: run them
    // concurrently, then publish paths and report failures in the
    // historical serial order (version, cache, data) so error
    // attribution and partial state are unchanged on failure.
    if (portableStorage != null) {
      await _initVersion();
    } else {
      final results = await Future.wait([
        _initBranch(() async {
          await _initVersion();
          return true;
        }),
        _initBranch(
          () async =>
              _writablePath((await getApplicationCacheDirectory()).path),
        ),
        _initBranch(
          () async =>
              _writablePath((await getApplicationSupportDirectory()).path),
        ),
      ]);
      for (final result in results) {
        if (result is _InitBranchFailure) {
          Error.throwWithStackTrace(result.error, result.stackTrace);
        }
      }
      cachePath = results[1] as String;
      dataPath = results[2] as String;
      if (isWindows) {
        final paths = await _prepareWindowsStoragePaths(
          dataPath: dataPath,
          cachePath: cachePath,
        );
        dataPath = paths.dataPath;
        cachePath = paths.cachePath;
      }
    }
    if (isAndroid) {
      externalStoragePath = (await getExternalStorageDirectory())!.path;
    }
    isInitialized = true;
  }

  /// Runs one [init] branch, capturing any failure so callers can report
  /// branches in a fixed order instead of completion order.
  Future<Object> _initBranch(Future<Object> Function() action) async {
    try {
      return await action();
    } catch (error, stackTrace) {
      return _InitBranchFailure(error, stackTrace);
    }
  }

  /// Returns [preferred] when the process can write there, otherwise a
  /// userdata directory next to the executable.
  ///
  /// Some Windows hosts deny writes to the roaming/local app data trees even
  /// though the ACLs look fine (restricted token, machine policy, or endpoint
  /// protection). Without this probe every cache write fails with
  /// PathAccessException and images never render, so fall back to a location
  /// the user can always write next to the app.
  Future<String> _writablePath(String preferred) async {
    if (!isDesktop) return preferred;
    if (await _isWritable(preferred)) return preferred;
    final fallback = p.join(
      p.dirname(Platform.resolvedExecutable),
      'userdata',
      p.basename(preferred),
    );
    if (await _isWritable(fallback)) {
      _reportPathFallback(
        'App data path $preferred is not writable; using $fallback',
      );
      return fallback;
    }
    _reportPathFallback('No writable app data path found; keeping $preferred');
    return preferred;
  }

  @visibleForTesting
  Future<String> writablePathForTesting(String preferred) =>
      _writablePath(preferred);

  /// Logging must never break startup: packaged builds have no console, and
  /// writing to the closed stdio handle throws.
  void _reportPathFallback(String message) {
    try {
      debugPrint(message);
    } catch (_) {
      // Ignored on purpose.
    }
  }

  Future<bool> _isWritable(String directory) async {
    try {
      await Directory(directory).create(recursive: true);
      final probe = File(p.join(directory, '.write-probe'));
      await probe.writeAsString('probe', flush: true);
      await probe.delete();
      return true;
    } on FileSystemException {
      return false;
    }
  }

  @visibleForTesting
  Future<void> migrateLegacyWindowsPathForTesting(String currentPath) {
    return _migrateLegacyWindowsPath(currentPath);
  }

  /// Resolves the stable system data and cache directories on Windows
  /// (including legacy directory migration and writability fallback).
  Future<({String dataPath, String cachePath})>
  resolveWindowsSystemStoragePaths() async {
    final cache = await _writablePath(
      (await getApplicationCacheDirectory()).path,
    );
    final data = await _writablePath(
      (await getApplicationSupportDirectory()).path,
    );
    return _prepareWindowsStoragePaths(dataPath: data, cachePath: cache);
  }

  @visibleForTesting
  Future<({String dataPath, String cachePath})>
  prepareWindowsStoragePathsForTesting({
    required String dataPath,
    required String cachePath,
  }) => _prepareWindowsStoragePaths(dataPath: dataPath, cachePath: cachePath);

  Future<({String dataPath, String cachePath})> _prepareWindowsStoragePaths({
    required String dataPath,
    required String cachePath,
  }) async {
    // PathProviderWindows appends the EXE's CompanyName and ProductName to
    // RoamingAppData/LocalAppData. Display metadata must not move stored data.
    String stablePath(String providerPath) {
      final normalized = p.normalize(providerPath);
      // The writability probe may have selected <exe>/userdata/<name>; that
      // directory was proven writable, so never rewrite it to a sibling
      // path the user may not be able to create.
      if (p.basename(p.dirname(normalized)) == 'userdata') {
        return normalized;
      }
      return p.join(
        p.dirname(p.dirname(normalized)),
        _windowsCompanyDirectory,
        _windowsProductDirectory,
      );
    }

    final data = stablePath(dataPath);
    final cache = stablePath(cachePath);
    await _migrateLegacyWindowsPath(data);
    await _migrateLegacyWindowsPath(cache);
    return (dataPath: data, cachePath: cache);
  }

  Future<void> _migrateLegacyWindowsPath(String currentPath) async {
    final normalizedCurrentPath = p.normalize(currentPath);
    final appDirectoryName = p.basename(normalizedCurrentPath);
    final companyDirectory = p.basename(p.dirname(normalizedCurrentPath));
    if (companyDirectory != _windowsCompanyDirectory ||
        appDirectoryName != _windowsProductDirectory) {
      return;
    }

    final baseDirectory = p.dirname(p.dirname(normalizedCurrentPath));
    final currentDirectory = Directory(normalizedCurrentPath);
    if (!await currentDirectory.exists()) {
      await currentDirectory.create(recursive: true);
    }

    for (final (company, product) in _legacyWindowsDirectories) {
      final legacyDirectory = Directory(
        p.join(baseDirectory, company, product),
      );
      if (!await legacyDirectory.exists()) {
        continue;
      }
      // A durable per-source marker stops later startups from resurrecting
      // files the user deliberately deleted from the migrated directory.
      // It is written only after the copy succeeds, so an interrupted
      // migration is retried on the next startup.
      final marker = File(
        p.join(
          currentDirectory.path,
          '.migration-complete-'
          '${company.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}-'
          '${product.replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')}',
        ),
      );
      if (await marker.exists()) continue;
      await _copyMissingDirectoryContents(legacyDirectory, currentDirectory);
      await marker.create(recursive: true);
    }
  }

  Future<void> _copyMissingDirectoryContents(
    Directory source,
    Directory destination,
  ) async {
    if (!await destination.exists()) {
      await destination.create(recursive: true);
    }

    await for (final entity in source.list(followLinks: false)) {
      final targetPath = p.join(destination.path, p.basename(entity.path));
      if (entity is Directory) {
        await _copyMissingDirectoryContents(entity, Directory(targetPath));
      } else if (entity is File) {
        final target = File(targetPath);
        if (!await target.exists()) {
          await target.parent.create(recursive: true);
          await entity.copy(targetPath);
        }
      }
    }
  }

  Future<void> _initVersion() async {
    final pubspec = await rootBundle.loadString("pubspec.yaml");
    final data = loadYaml(pubspec);
    buildVersion = data["version"].toString();
    version = buildVersion.split('+').first;
  }
}

class _InitBranchFailure {
  const _InitBranchFailure(this.error, this.stackTrace);
  final Object error;
  final StackTrace stackTrace;
}

// ignore: non_constant_identifier_names
final App = _App();
