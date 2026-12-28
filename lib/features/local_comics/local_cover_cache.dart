import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/file_system.dart';

const localCoverCacheDirName = 'local_cover_cache';

/// Internal disk cache for SAF-backed local comic covers so scrolling the
/// local library avoids repeated SAF ContentResolver round trips.
class LocalCoverCache {
  LocalCoverCache({String Function()? cachePathProvider})
    : _cachePathProvider = cachePathProvider ?? (() => App.cachePath);

  static LocalCoverCache instance = LocalCoverCache();

  final String Function() _cachePathProvider;

  Directory get _dir =>
      Directory(FilePath.join(_cachePathProvider(), localCoverCacheDirName));

  String _cacheFileName(String baseDir, String cover) {
    final key = '$baseDir|$cover';
    return md5.convert(utf8.encode(key)).toString();
  }

  File _fileFor(String baseDir, String cover) =>
      File(FilePath.join(_dir.path, _cacheFileName(baseDir, cover)));

  Future<Uint8List?> read({
    required String baseDir,
    required String cover,
  }) async {
    try {
      final file = _fileFor(baseDir, cover);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return bytes.isEmpty ? null : bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> write({
    required String baseDir,
    required String cover,
    required Uint8List bytes,
  }) async {
    if (bytes.isEmpty) return;
    try {
      await _dir.create(recursive: true);
      final target = _fileFor(baseDir, cover);
      final tmp = File('${target.path}.tmp');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(target.path);
    } catch (_) {
      // Cover caching is best effort and must never break cover display.
    }
  }

  Future<void> evict({required String baseDir, required String cover}) async {
    try {
      final file = _fileFor(baseDir, cover);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<void> clear() async {
    try {
      if (await _dir.exists()) {
        await _dir.delete(recursive: true);
      }
    } catch (_) {}
  }
}
