import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../network/images.dart';
import '../network/request_scope.dart';
import 'cache_manager.dart';
import 'cover_cache_record.dart';

/// One cover. [listUrl] keeps a list tile's URL distinct from a detail URL.
@immutable
class ComicCoverIdentity {
  const ComicCoverIdentity(this.sourceKey, this.id, {this.listUrl});

  final String sourceKey;
  final String id;
  final String? listUrl;

  String get storageKey => jsonEncode([sourceKey, id, listUrl]);

  @override
  bool operator ==(Object other) =>
      other is ComicCoverIdentity &&
      other.sourceKey == sourceKey &&
      other.id == id &&
      other.listUrl == listUrl;

  @override
  int get hashCode => Object.hash(sourceKey, id, listUrl);

  @override
  String toString() => storageKey;
}

@immutable
class ComicCoverMetadata {
  const ComicCoverMetadata({required this.url, this.title});

  final String url;
  final String? title;

  Map<String, dynamic> toJson() => {
    'url': url,
    if (title != null) 'title': title,
  };
}

@immutable
class ComicCoverSnapshot {
  const ComicCoverSnapshot({
    required this.url,
    required this.cacheKey,
    this.checkedAt,
  });

  final String url;
  final String cacheKey;
  final DateTime? checkedAt;
}

class CoverChangeNotifier extends ChangeNotifier {
  void emit() => notifyListeners();
}

class ComicCoverLease {
  ComicCoverLease._(this._entry, this._release) : changes = _entry.changes;

  final _CoverEntry _entry;
  final void Function(_CoverEntry) _release;
  final Listenable changes;

  ComicCoverSnapshot? get snapshot => _entry.snapshot;

  void release() => _release(_entry);
}

typedef ComicCoverMetadataLoader =
    Future<ComicCoverMetadata?> Function(
      ComicCoverIdentity identity,
      RequestScope scope,
    );

typedef ComicCoverImageLoader =
    Future<ThumbnailRefreshResult> Function(
      String url,
      ComicCoverIdentity identity,
      RequestScope scope,
      CoverCacheRecord? previous,
      Uint8List? cachedBytes,
      bool force,
    );

typedef ComicCoverImageValidator = Future<void> Function(Uint8List bytes);

/// Validates a candidate cover before it becomes the visible/stored version.
class ComicCoverManager {
  ComicCoverManager({
    required this.cache,
    required this.loadMetadata,
    ComicCoverImageLoader? loadImage,
    ComicCoverImageValidator? validateImage,
    DateTime Function()? now,
    void Function() Function(ComicCoverIdentity)? captureOwner,
    this.freshness = const Duration(hours: 24),
    this.retryDelay = const Duration(minutes: 5),
  }) : _loadImage = loadImage ?? _defaultLoadImage,
       _validate = validateImage ?? validateCoverBytes,
       _now = now ?? DateTime.now,
       _captureOwner = captureOwner ?? ((_) => () {});

  static ComicCoverManager? instance;

  final CacheManager cache;
  final ComicCoverMetadataLoader loadMetadata;
  final ComicCoverImageLoader _loadImage;
  final ComicCoverImageValidator _validate;
  final DateTime Function() _now;
  final void Function() Function(ComicCoverIdentity) _captureOwner;
  final Duration freshness;
  final Duration retryDelay;

  final _entries = <ComicCoverIdentity, _CoverEntry>{};
  final _tasks = <Future<void>, RequestScope>{};
  final _slots = Queue<Completer<void>>();
  int _running = 0;
  bool _closed = false;

  bool get isClosed => _closed;

  static Future<ThumbnailRefreshResult> _defaultLoadImage(
    String url,
    ComicCoverIdentity identity,
    RequestScope scope,
    CoverCacheRecord? previous,
    Uint8List? cachedBytes,
    bool force,
  ) => ImageDownloader.refreshThumbnail(
    url,
    identity.sourceKey,
    identity.id,
    scope,
    validators: previous?.validators,
    cachedBytes: cachedBytes,
    force: force,
  );

  /// Decode one frame; a corrupt candidate must never replace a good cover.
  static Future<void> validateCoverBytes(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      codec = await descriptor.instantiateCodec(
        targetWidth: 64,
        targetHeight: 64,
      );
      final frame = await codec.getNextFrame();
      frame.image.dispose();
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  _CoverEntry _entry(ComicCoverIdentity identity, String url) {
    var entry = _entries[identity];
    if (entry == null) {
      entry = _CoverEntry(identity, url);
      _entries[identity] = entry;
      // ponytail: bounded identity table, evict idle entries if a session ever grows past 512.
      if (_entries.length > 512) {
        _entries.removeWhere(
          (key, value) =>
              value.leases == 0 &&
              value.work == null &&
              !identical(value, entry),
        );
      }
    } else if (entry.url != url && url.isNotEmpty) {
      entry.url = url;
      entry.cacheKey = null;
    }
    return entry;
  }

  ComicCoverLease acquire(ComicCoverIdentity identity, String url) {
    if (_closed) throw StateError('ComicCoverManager is closed');
    final entry = _entry(identity, url);
    entry.leases++;
    entry.timer?.cancel();
    entry.timer = null;
    _schedule(entry);
    return ComicCoverLease._(entry, _release);
  }

  void _release(_CoverEntry entry) {
    if (entry.leases <= 0) return;
    entry.leases--;
    if (entry.leases > 0) return;
    final delay = _nextDelay(entry);
    if (delay != null) entry.timer = Timer(delay, () => _schedule(entry));
  }

  Duration? _nextDelay(_CoverEntry entry) {
    final checkedAt = entry.record?.checkedAt;
    if (checkedAt == null) return null;
    final delay = checkedAt.add(retryDelay).difference(_now());
    return delay > Duration.zero ? delay : Duration.zero;
  }

  /// Pause the caller's metadata publication until validation succeeds.
  void Function(ComicCoverMetadata) captureMetadata(
    ComicCoverIdentity identity, {
    void Function(ComicCoverMetadata)? persist,
  }) {
    final entry = _entry(identity, '');
    final generation = ++entry.generation;
    final release = _captureOwner(identity);
    var published = false;
    return (metadata) {
      if (_closed || published || generation != entry.generation) {
        release();
        return;
      }
      published = true;
      try {
        persist?.call(metadata);
      } finally {
        release();
      }
      entry.pendingMetadata = metadata;
      entry.url = metadata.url;
      _schedule(entry);
    };
  }

  ComicCoverSnapshot? snapshotFor(ComicCoverIdentity identity) =>
      _entries[identity]?.snapshot;

  /// A version was evicted under us: drop it and fetch a fresh one.
  void reportMissingVersion(ComicCoverIdentity identity, String cacheKey) {
    final entry = _entries[identity];
    if (entry == null || entry.cacheKey != cacheKey) return;
    entry.cacheKey = null;
    entry.record = null;
    entry.changes.emit();
    _schedule(entry, force: true);
  }

  Future<void> refresh(
    ComicCoverIdentity identity,
    String url, {
    RequestScope? parent,
  }) {
    final entry = _entry(identity, url);
    entry.generation++;
    entry.timer?.cancel();
    return _schedule(entry, force: true, parent: parent);
  }

  Future<void> _schedule(
    _CoverEntry entry, {
    bool force = false,
    RequestScope? parent,
  }) {
    if (_closed) return Future.value();
    final current = entry.work;
    if (current != null) return current;
    if (!force &&
        entry.record != null &&
        entry.cacheKey != null &&
        entry.record!.checkedAt.add(freshness).isAfter(_now())) {
      return Future.value();
    }
    final scope = RequestScope(parent: parent);
    final task = _run(entry, scope, force);
    entry.work = task;
    _tasks[task] = scope;
    return task.whenComplete(() {
      _tasks.remove(task);
      if (identical(entry.work, task)) entry.work = null;
      scope.dispose();
    });
  }

  Future<void> _run(_CoverEntry entry, RequestScope scope, bool force) async {
    final identity = entry.identity;
    final generation = entry.generation;
    await _acquireSlot(scope);
    try {
      scope.check();
      ComicCoverMetadata? metadata;
      if (identity.listUrl == null) {
        metadata = entry.pendingMetadata ?? await loadMetadata(identity, scope);
        scope.check();
        entry.pendingMetadata = null;
      }
      final url = identity.listUrl ?? metadata?.url ?? entry.url;
      if (url.isEmpty || url.startsWith('file://')) return;
      final previous = entry.record != null && entry.record!.url == url
          ? entry.record
          : null;
      Uint8List? cachedBytes;
      if (previous != null) {
        final file = await cache.findCache(previous.cacheKey);
        if (file != null) {
          try {
            cachedBytes = await file.readAsBytes();
          } on Exception {
            // Eviction may finish between finding and opening the file.
          }
        }
      }
      scope.check();
      final result = await _loadImage(
        url,
        identity,
        scope,
        previous,
        cachedBytes,
        force,
      );
      scope.check();
      await _validate(result.bytes);
      scope.check();
      if (generation != entry.generation) return;
      final contentKey =
          'cover:${identity.storageKey}:${sha256.convert(result.bytes)}';
      await cache.writeCache(contentKey, result.bytes);
      scope.check();
      final record = CoverCacheRecord(
        url: url,
        cacheKey: contentKey,
        checkedAt: _now(),
        validators: result.validators,
      );
      await cache.writeCoverRecord(identity.storageKey, record);
      scope.check();
      if (generation != entry.generation) return;
      entry.url = url;
      entry.record = record;
      entry.cacheKey = contentKey;
      entry.changes.emit();
    } on RequestCancelled {
      rethrow;
    } catch (error, stack) {
      // Keep the last validated cover when validation or refresh fails.
      // Ignore the diagnostic here; listeners keep the previous snapshot.
      assert(() {
        debugPrint('Comic cover refresh failed: $error\n$stack');
        return true;
      }());
    } finally {
      _releaseSlot();
    }
  }

  Future<void> _acquireSlot(RequestScope scope) async {
    while (_running >= 2) {
      final waiter = Completer<void>();
      _slots.add(waiter);
      await Future.any<void>([
        waiter.future,
        scope.whenCancelled.then((_) => throw const RequestCancelled()),
      ]);
      scope.check();
    }
    _running++;
  }

  void _releaseSlot() {
    if (_slots.isNotEmpty) {
      _slots.removeFirst().complete();
      return;
    }
    _running--;
  }

  Future<void Function()> prepareForExit() async {
    _closed = true;
    for (final entry in _entries.values) {
      entry.timer?.cancel();
      entry.scope?.cancel();
    }
    await Future.wait<void>(
      _tasks.keys.map(
        (task) => task.catchError((Object error, StackTrace stack) {}),
      ),
    );
    return () {
      for (final entry in _entries.values) {
        entry.timer?.cancel();
        entry.scope?.dispose();
        entry.changes.dispose();
      }
      _entries.clear();
    };
  }

  Future<void> dispose() async => (await prepareForExit())();
}

class _CoverEntry {
  _CoverEntry(this.identity, this.url);

  final ComicCoverIdentity identity;
  String url;
  int leases = 0;
  int generation = 0;
  Future<void>? work;
  RequestScope? scope;
  Timer? timer;
  ComicCoverMetadata? pendingMetadata;
  CoverCacheRecord? record;
  String? cacheKey;
  final changes = CoverChangeNotifier();

  ComicCoverSnapshot? get snapshot => cacheKey == null
      ? null
      : ComicCoverSnapshot(
          url: url,
          cacheKey: cacheKey!,
          checkedAt: record?.checkedAt,
        );
}
