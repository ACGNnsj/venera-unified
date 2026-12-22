import 'package:flutter/foundation.dart';

import 'comic_type.dart';

typedef HistoryType = ComicType;

/// Minimal comic metadata required to create or update a reading history item.
abstract mixin class HistoryMixin {
  String get title;

  String? get subTitle;

  String get cover;

  String get id;

  int? get maxPage => null;

  HistoryType get historyType;
}

/// Read-only completion view of the history store. The favorites view reads
/// reading completion through this contract so it never depends on the
/// history feature; the concrete history manager implements it.
abstract interface class HistoryCompletionStore implements Listenable {
  bool get isInitialized;

  int get connectionGeneration;

  Future<Set<(String, int)>> completedAmongAsync(
    Iterable<(String, int)> identities,
  );
}
