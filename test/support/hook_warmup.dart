import 'dart:convert';
import 'dart:io';

/// Entrypoint used to trigger the Dart hooks link phase (see
/// `startProbeProcess` in dart_vm.dart): `dart run` on this file generates
/// `.dart_tool/native_assets.yaml` and stages shared libraries into an
/// ephemeral temp dir that Dart 3.14 deletes when `dart run` exits.
/// Copy any referenced `absolute` assets into `.dart_tool/probe_native_assets/`
/// and rewrite `.dart_tool/native_assets.yaml` while the temp dir is alive.
void main() {
  final mapping = File('.dart_tool/native_assets.yaml');
  if (!mapping.existsSync()) return;
  final raw = mapping.readAsStringSync();
  final body = raw
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('#'))
      .join('\n')
      .trim();
  if (body.isEmpty) return;
  final Object? decoded;
  try {
    decoded = jsonDecode(body);
  } on FormatException {
    return;
  }
  if (decoded is! Map<String, dynamic>) return;
  final nativeAssets = decoded['native-assets'];
  if (nativeAssets is! Map<String, dynamic>) return;

  final persistRoot = Directory('.dart_tool/probe_native_assets');
  var changed = false;

  for (final targetEntry in nativeAssets.entries) {
    final targetName = targetEntry.key;
    final assets = targetEntry.value;
    if (assets is! Map<String, dynamic>) continue;
    for (final assetEntry in assets.entries) {
      final spec = assetEntry.value;
      if (spec is! List || spec.length < 2) continue;
      if (spec[0] != 'absolute' || spec[1] is! String) continue;
      final sourcePath = spec[1] as String;
      final source = File(sourcePath);
      if (!source.existsSync()) continue;
      final segments = source.uri.pathSegments;
      final fileName = segments.isNotEmpty ? segments.last : '';
      if (fileName.isEmpty) continue;
      final targetDir = Directory(
        '${persistRoot.path}${Platform.pathSeparator}$targetName',
      )..createSync(recursive: true);
      final dest = File('${targetDir.path}${Platform.pathSeparator}$fileName');
      if (source.absolute.path != dest.absolute.path) {
        source.copySync(dest.path);
        spec[1] = dest.absolute.path;
        changed = true;
      }
    }
  }

  if (changed) {
    final tmp = File('${mapping.path}.tmp');
    tmp.writeAsStringSync(
      '# Native assets mapping for host OS in JIT mode.\n'
      '# Persisted by test/support/hook_warmup.dart.\n'
      '${jsonEncode(decoded)}\n',
    );
    tmp.renameSync(mapping.path);
  }
}
