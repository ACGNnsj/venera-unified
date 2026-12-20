import 'package:flutter/foundation.dart';

/// Signals that a source was hidden or shown again.
///
/// Views that cache source-derived lists (history summary, follow-up
/// previews) listen here instead of waiting for a sync event.
class SourceVisibility extends ChangeNotifier {
  SourceVisibility._();

  static final SourceVisibility instance = SourceVisibility._();

  void notifyChanged() => notifyListeners();
}
