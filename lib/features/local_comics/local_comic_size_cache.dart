import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/file_system.dart';

import 'local_comic_model.dart';

const _sizeCacheFileName = 'local_comic_sizes.json';
const _defaultMaxConcurrency = 3;

Future<int> _computeDirectorySize(String baseDir) async {
  var bytes = 0;
  await for (final entity in Directory(
    baseDir,
  ).list(recursive: true, followLinks: false)) {
    if (entity is File) bytes += await entity.length();
  }
  return bytes;
}

class _CachedComicSize {
  const _CachedComicSize({required this.bytes, required this.signature});

  final int bytes;
  final String signature;

  Map<String, Object> toJson() => {'bytes': bytes, 'sig': signature};

  static _CachedComicSize? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final bytes = raw['bytes'];
    final sig = raw['sig'];
    if (bytes is! int || bytes < 0 || sig is! String) return null;
    return _CachedComicSize(bytes: bytes, signature: sig);
  }
}

/// Persistent size cache for local/SAF comic directories with bounded
/// concurrency so scrolling large SAF libraries does not flood SAF workers.
class LocalComicSizeCache {
  LocalComicSizeCache({
    String Function()? cachePathProvider,
    int maxConcurrency = _defaultMaxConcurrency,
    Duration flushDelay = const Duration(milliseconds: 400),
  }) : _cachePathProvider = cachePathProvider ?? (() => App.cachePath),
       _maxConcurrency = maxConcurrency < 1 ? 1 : maxConcurrency,
       _flushDelay = flushDelay;

  static LocalComicSizeCache instance = LocalComicSizeCache();

  final String Function() _cachePathProvider;
  final int _maxConcurrency;
  final Duration _flushDelay;

  final Map<String, _CachedComicSize> _entries = {};
  final Map<String, Future<int>> _inFlight = {};
  final Map<String, int> _keyGeneration = {};
  final Queue<void Function()> _queue = Queue<void Function()>();

  bool _loaded = false;
  Future<void>? _loading;
  int _activeWorkers = 0;
  Timer? _flushTimer;
  Future<void>? _flushing;
  bool _dirty = false;
  int _generation = 0;

  static String signatureFor(LocalComic comic) {
    final chapters = comic.downloadedChapters.length;
    final missing = comic.missingImageCount;
    return '$chapters:${comic.cover}:${comic.isIncomplete ? 1 : 0}:$missing';
  }

  File get _cacheFile =>
      File(FilePath.join(_cachePathProvider(), _sizeCacheFileName));

  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _loadFromDisk();
  }

  Future<void> _loadFromDisk() async {
    final gen = _generation;
    try {
      final file = _cacheFile;
      if (await file.exists()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map && gen == _generation) {
          for (final entry in decoded.entries) {
            final key = entry.key;
            final parsed = _CachedComicSize.fromJson(entry.value);
            if (key is String && parsed != null) {
              _entries.putIfAbsent(key, () => parsed);
            }
          }
        }
      }
    } catch (_) {
      // Corrupt or unreadable cache file is ignored and rebuilt on demand.
    } finally {
      if (gen == _generation) {
        _loaded = true;
        _loading = null;
      }
    }
  }

  Future<int> getOrCompute(
    LocalComic comic, {
    required String baseDir,
    Future<int> Function(String baseDir)? compute,
  }) async {
    await _ensureLoaded();
    final key = baseDir;
    final sig = signatureFor(comic);
    final cached = _entries[key];
    if (cached != null && cached.signature == sig) {
      return cached.bytes;
    }

    final existing = _inFlight[key];
    if (existing != null) return existing;

    final gen = _generation;
    final keyGen = _keyGeneration[key] ?? 0;
    final completer = Completer<int>();
    _inFlight[key] = completer.future;

    void start() {
      _activeWorkers++;
      final fn = compute ?? _computeDirectorySize;
      fn(baseDir)
          .then(
            (bytes) {
              if (gen == _generation && (_keyGeneration[key] ?? 0) == keyGen) {
                _entries[key] = _CachedComicSize(bytes: bytes, signature: sig);
                _scheduleFlush();
              }
              if (!completer.isCompleted) completer.complete(bytes);
            },
            onError: (Object error, StackTrace stack) {
              if (!completer.isCompleted) {
                completer.completeError(error, stack);
              }
            },
          )
          .whenComplete(() {
            _activeWorkers--;
            if (identical(_inFlight[key], completer.future)) {
              _inFlight.remove(key);
            }
            _pumpQueue();
          });
    }

    if (_activeWorkers < _maxConcurrency) {
      start();
    } else {
      _queue.add(start);
    }

    return completer.future;
  }

  void _pumpQueue() {
    while (_activeWorkers < _maxConcurrency && _queue.isNotEmpty) {
      final next = _queue.removeFirst();
      next();
    }
  }

  void invalidate(String baseDir) {
    _keyGeneration[baseDir] = (_keyGeneration[baseDir] ?? 0) + 1;
    final removed = _entries.remove(baseDir);
    _inFlight.remove(baseDir);
    if (removed != null) {
      _scheduleFlush();
    }
  }

  void _scheduleFlush() {
    _dirty = true;
    _flushTimer?.cancel();
    _flushTimer = Timer(_flushDelay, () {
      unawaited(flush());
    });
  }

  Future<void> flush() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    if (!_dirty) return;
    final ongoing = _flushing;
    if (ongoing != null) {
      await ongoing;
      if (!_dirty) return;
    }
    _dirty = false;
    final gen = _generation;
    final snapshot = <String, Object>{
      for (final entry in _entries.entries) entry.key: entry.value.toJson(),
    };
    final task = _writeSnapshot(snapshot, gen);
    _flushing = task;
    try {
      await task;
    } finally {
      if (identical(_flushing, task)) _flushing = null;
    }
  }

  Future<void> _writeSnapshot(Map<String, Object> snapshot, int gen) async {
    try {
      if (gen != _generation) return;
      final file = _cacheFile;
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(jsonEncode(snapshot));
      if (gen != _generation) {
        if (await tmp.exists()) await tmp.delete();
        return;
      }
      await tmp.rename(file.path);
    } catch (_) {
      // Cache persistence is best effort.
    }
  }

  Future<void> clear() async {
    _generation++;
    _flushTimer?.cancel();
    _flushTimer = null;
    _dirty = false;
    _loaded = true;
    _loading = null;
    _entries.clear();
    _inFlight.clear();
    _keyGeneration.clear();
    try {
      final file = _cacheFile;
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  @visibleForTesting
  int get cachedCount => _entries.length;
}
