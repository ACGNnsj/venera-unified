/// Outcome of one background follow-up pass.
class FollowUpdateSummary {
  const FollowUpdateSummary({
    required this.updated,
    this.errors = 0,
    this.comics = const [],
  });

  /// Number of comics that received new chapters.
  final int updated;

  /// Number of comics whose update failed.
  final int errors;

  /// Titles of the updated comics, when the host knows them.
  final List<String> comics;

  bool get hasUpdates => updated > 0;
}

/// Receives the outcome of a background pass.
abstract class FollowUpdateNotifier {
  Future<void> notify(FollowUpdateSummary summary);
}

/// Runs one background pass and reports the outcome once.
///
/// The pass decides how many comics changed; the runner only turns that
/// into a notification request, and only when something changed.
class FollowUpdateBackgroundRunner {
  FollowUpdateBackgroundRunner({
    required this.run,
    required this.notifier,
    this.onError,
  });

  final Future<FollowUpdateSummary> Function() run;
  final FollowUpdateNotifier notifier;
  final void Function(Object error, StackTrace stack)? onError;

  /// Runs one pass and notifies the host when it found new chapters.
  ///
  /// Returns false when the pass itself failed. A failed notification is
  /// reported through [onError] but does not fail the pass.
  Future<bool> execute() async {
    final FollowUpdateSummary summary;
    try {
      summary = await run();
    } catch (error, stack) {
      onError?.call(error, stack);
      return false;
    }
    if (!summary.hasUpdates) return true;
    try {
      await notifier.notify(summary);
    } catch (error, stack) {
      onError?.call(error, stack);
    }
    return true;
  }
}

/// Registry of the background pass triggered by the app lifecycle.
///
/// The host registers its pass while the follow-up service lives and the
/// lifecycle hook calls [trigger] when the app moves to the background.
abstract final class FollowUpdateBackground {
  static Future<bool> Function()? _run;

  /// Registers the pass to run in the background.
  static void register(Future<bool> Function() run) => _run = run;

  /// Removes a previously registered pass.
  static void unregister(Future<bool> Function() run) {
    if (identical(_run, run)) _run = null;
  }

  /// Runs the registered pass once. Returns false when nothing is registered.
  static Future<bool> trigger() async {
    final run = _run;
    if (run == null) return false;
    return run();
  }
}
