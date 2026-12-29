import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

String dartExecutable() => _findDart(preferVm: true);

/// Full `dart` CLI executable (never `dartvm`): used only to warm up
/// build-hook native assets. It must not spawn probes: the CLI frontend runs
/// scripts in a wrapper child process, breaking pid matching/kill semantics.
String dartCliExecutable() => _findDart(preferVm: false);

/// Spawns a fixture probe script as a raw child process (preferring dartvm,
/// which runs the script in-process so pid matching and kill semantics hold).
/// [args] is the usual `--packages=...`, script path, and probe arguments.
///
/// Since sqlite3 3.x loads SQLite through build-hook native assets, raw
/// children can only resolve `sqlite3_initialize` when the hooks output
/// (`.dart_tool/native_assets.yaml` + the referenced shared library) exists.
/// The flutter tool does not generate it, so the first spawn warms it up via
/// a one-off `dart run` of [hookWarmupScript] (which persists the ephemeral
/// temp-dir libraries into `.dart_tool/probe_native_assets/`); later spawns
/// skip the warmup once the mapping points to existing sqlite3 libraries.
Future<Process> startProbeProcess(List<String> args) async {
  await _ensureNativeAssets();
  return Process.start(dartExecutable(), args);
}

/// Warmup script that triggers the hooks link phase and persists native assets.
const hookWarmupScript = 'test/support/hook_warmup.dart';

bool _nativeAssetsReady() {
  final mapping = File('.dart_tool/native_assets.yaml');
  if (!mapping.existsSync()) return false;
  final raw = mapping.readAsStringSync();
  if (!raw.contains('sqlite3')) return false;
  final body = raw
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('#'))
      .join('\n')
      .trim();
  if (body.isEmpty) return false;
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return false;
  }
  if (decoded is! Map<String, dynamic>) return false;
  final nativeAssets = decoded['native-assets'];
  if (nativeAssets is! Map<String, dynamic>) return false;

  var foundSqlite = false;
  for (final assets in nativeAssets.values) {
    if (assets is! Map<String, dynamic>) continue;
    for (final entry in assets.entries) {
      if (!entry.key.contains('sqlite3')) continue;
      final spec = entry.value;
      if (spec is! List || spec.length < 2) return false;
      if (spec[0] == 'absolute') {
        final path = spec[1];
        if (path is! String || !File(path).existsSync()) return false;
      }
      foundSqlite = true;
    }
  }
  return foundSqlite;
}

Future<void> _ensureNativeAssets() async {
  // ponytail: no per-isolate latch — a timed-out first warmup used to poison
  // later tests in this isolate, which then skipped the retry and spawned
  // probes without assets. The lock file is the cross-process mutex; every
  // call re-checks the mapping, which costs one file read when ready.
  if (_nativeAssetsReady()) return;
  final lockFile = File('.dart_tool/native_assets.lock');
  await lockFile.parent.create(recursive: true);
  final deadline = DateTime.now().add(const Duration(seconds: 180));
  while (true) {
    if (_nativeAssetsReady()) return;
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('hook warmup timed out waiting for sqlite3 assets');
    }
    var ownsLock = false;
    try {
      lockFile.createSync(exclusive: true);
      ownsLock = true;
    } on FileSystemException {
      // Another test process is warming the hooks; wait for its yaml.
    }
    if (!ownsLock) {
      try {
        final modified = lockFile.lastModifiedSync();
        if (DateTime.now().difference(modified) > const Duration(seconds: 90)) {
          lockFile.deleteSync();
          continue;
        }
      } on FileSystemException {
        continue;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
      continue;
    }
    try {
      if (_nativeAssetsReady()) return;
      final result = await Process.run(dartCliExecutable(), [
        'run',
        hookWarmupScript,
      ]);
      if (result.exitCode != 0) {
        throw StateError(
          'hook warmup failed (exit ${result.exitCode}): ${result.stderr}',
        );
      }
      if (!_nativeAssetsReady()) {
        throw StateError('hook warmup did not generate sqlite3 assets');
      }
      return;
    } finally {
      try {
        lockFile.deleteSync();
      } on FileSystemException {
        // Lock already gone.
      }
    }
  }
}

String _findDart({required bool preferVm}) {
  final executable = Platform.isWindows ? 'dart.exe' : 'dart';
  var directory = File(Platform.resolvedExecutable).parent;
  while (true) {
    for (final relative in [
      'bin/cache/dart-sdk/bin/$executable',
      'bin/$executable',
    ]) {
      final candidate = File(p.join(directory.path, relative));
      if (candidate.existsSync()) {
        final vm = File(
          p.join(
            candidate.parent.path,
            Platform.isWindows ? 'dartvm.exe' : 'dartvm',
          ),
        );
        if (!preferVm) return candidate.path;
        return vm.existsSync() ? vm.path : candidate.path;
      }
    }
    final parent = directory.parent;
    if (parent.path == directory.path) break;
    directory = parent;
  }
  throw StateError('Cannot locate the Dart SDK executable without a shell');
}
