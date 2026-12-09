import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/follow_updates/follow_update_background.dart';

class _RecordingNotifier implements FollowUpdateNotifier {
  final summaries = <FollowUpdateSummary>[];

  @override
  Future<void> notify(FollowUpdateSummary summary) async {
    summaries.add(summary);
  }
}

void main() {
  group('FollowUpdateSummary', () {
    test('reports updates only for a positive count', () {
      expect(const FollowUpdateSummary(updated: 2).hasUpdates, isTrue);
      expect(const FollowUpdateSummary(updated: 0).hasUpdates, isFalse);
    });
  });

  group('FollowUpdateBackgroundRunner', () {
    test('notifies once when a background pass found updates', () async {
      final notifier = _RecordingNotifier();
      final runner = FollowUpdateBackgroundRunner(
        run: () async => const FollowUpdateSummary(updated: 3),
        notifier: notifier,
      );

      expect(await runner.execute(), isTrue);
      expect(notifier.summaries, hasLength(1));
      expect(notifier.summaries.single.updated, 3);
    });

    test('stays silent when a background pass found no updates', () async {
      final notifier = _RecordingNotifier();
      final runner = FollowUpdateBackgroundRunner(
        run: () async => const FollowUpdateSummary(updated: 0),
        notifier: notifier,
      );

      expect(await runner.execute(), isTrue);
      expect(notifier.summaries, isEmpty);
    });

    test('reports a failed pass without notifying', () async {
      final notifier = _RecordingNotifier();
      final failures = <Object>[];
      final failure = StateError('update failed');
      final runner = FollowUpdateBackgroundRunner(
        run: () async => throw failure,
        notifier: notifier,
        onError: (error, stack) => failures.add(error),
      );

      expect(await runner.execute(), isFalse);
      expect(failures, [failure]);
      expect(notifier.summaries, isEmpty);
    });
  });
}
