import 'package:flutter/widgets.dart';

import 'favorites_store_contract.dart';

/// Supplies the [FavoritesStore] used by views outside the favorites
/// feature. Production provides the same manager instance the favorites
/// feature's own scope supplies, so captured-store identity checks in the
/// local library hold for the whole operation.
class FavoritesStoreScope extends InheritedWidget {
  const FavoritesStoreScope({
    super.key,
    required this.store,
    required super.child,
  });

  final FavoritesStore store;

  static FavoritesStore read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<FavoritesStoreScope>()!.store;

  @override
  bool updateShouldNotify(FavoritesStoreScope oldWidget) =>
      !identical(store, oldWidget.store);
}
