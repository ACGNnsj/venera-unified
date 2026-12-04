import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';

/// Builds a one-entry zip archive.
List<int> buildZip(String name, List<int> data) {
  final archive = Archive()..addFile(ArchiveFile(name, data.length, data));
  return ZipEncoder().encode(archive);
}

void main() {
  late Directory tempDir;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('font_patch_archive_test');
  });

  tearDown(() {
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  /// A truncated archive is what a half-written download looks like.
  File damagedZip() {
    final bytes = buildZip(
      'HarmonyOS_Sans_SC_Regular.ttf',
      List<int>.filled(4096, 65),
    );
    return File('${tempDir.path}/HarmonyOS-Sans.zip')
      ..writeAsBytesSync(bytes.sublist(0, bytes.length - 24));
  }

  test('a damaged font archive fails checksum verification', () async {
    final zip = damagedZip();
    await expectLater(
      extractFileToDisk(zip.path, '${tempDir.path}/assets/', verify: true),
      throwsA(isA<FormatException>()),
    );
  });

  test('without verification the same damage is unpacked silently', () async {
    final zip = damagedZip();
    await extractFileToDisk(zip.path, '${tempDir.path}/assets/');
  });

  test('patch/font.dart extracts the downloaded archive with verification', () {
    final source = File('patch/font.dart').readAsStringSync();
    expect(source, contains('verify: true'));
  });
}
