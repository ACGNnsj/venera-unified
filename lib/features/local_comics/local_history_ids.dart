import 'package:flutter/foundation.dart';
import 'package:venera_unified/foundation/comic_type.dart';

/// Bridges reading-history timestamps and occupied local comic IDs into
/// [LocalManager] without introducing a direct dependency on the history
/// feature.
class LocalHistoryBridge {
  static Map<(String, int), DateTime> Function()? _reader;
  static Listenable? _changes;
  static Set<String>? _cachedLocalIds;

  static void _invalidate() {
    _cachedLocalIds = null;
  }

  static void configure({
    Map<(String, int), DateTime> Function()? readHistoryTimes,
    Listenable? historyChanges,
  }) {
    _changes?.removeListener(_invalidate);
    _reader = readHistoryTimes;
    _changes = historyChanges;
    _cachedLocalIds = null;
    _changes?.addListener(_invalidate);
  }

  static Listenable? get changes => _changes;

  static Map<(String, int), DateTime> readTimes() => _reader?.call() ?? const {};

  static Set<String> readLocalIds() {
    final cached = _cachedLocalIds;
    if (cached != null) return cached;
    final ids = <String>{};
    for (final key in readTimes().keys) {
      if (key.$2 == ComicType.local.value) {
        ids.add(key.$1);
      }
    }
    if (_changes != null) {
      _cachedLocalIds = ids;
    }
    return ids;
  }
}
