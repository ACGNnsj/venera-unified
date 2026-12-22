import 'package:flutter/widgets.dart';

import 'history_contract.dart';

/// Supplies the [HistoryCompletionStore] used by the favorites view.
///
/// Mirrors the history feature's own scope: production provides one shared
/// history manager instance to both scopes, so the identity and generation
/// checks in the favorites page observe the same store the history pages
/// write to. When no scope is present the favorites page treats reading
/// completion as unavailable instead of constructing a store.
class HistoryStoreScope extends InheritedWidget {
  const HistoryStoreScope({
    super.key,
    required this.store,
    required super.child,
  });

  final HistoryCompletionStore store;

  @override
  bool updateShouldNotify(HistoryStoreScope oldWidget) =>
      !identical(store, oldWidget.store);
}
