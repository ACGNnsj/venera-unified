import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/follow_updates/follow_updates_api.dart';

class _FakeTimer implements Timer {
  _FakeTimer(this.duration, this.callback);

  final Duration duration;
  final void Function(Timer timer) callback;
  bool cancelled = false;

  @override
  bool get isActive => !cancelled;

  @override
  int get tick => 0;

  @override
  void cancel() => cancelled = true;

  /// Fires the callback once, like the real timer would.
  void fire(Duration duration) => callback(this);
}

class _Task implements FollowUpdateTask {
  _Task() {
    addTearDown(dispose);
  }

  final controller = StreamController<int>();
  final finished = Completer<void>();

  void dispose() {
    unawaited(controller.close());
  }

  @override
  Stream<int> get updatedCounts => controller.stream;

  @override
  Future<void> get done => finished.future;

  @override
  void cancel() {}
}

void main() {
  test('polls with an injected timer and stops it with the service', () async {
    final timers = <_FakeTimer>[];
    final tasks = <_Task>[];
    final service = FollowUpdatesService(
      folder: () => 'folder',
      isChecking: () => false,
      waitForDownload: () async {},
      createTask: (_) {
        final task = _Task();
        tasks.add(task);
        return task;
      },
      onUpdated: () {},
      onError: (_, _) {},
      timerFactory: (duration, callback) {
        final timer = _FakeTimer(duration, callback);
        timers.add(timer);
        return timer;
      },
    );
    addTearDown(() async {
      service.stop();
      for (final task in tasks) {
        if (!task.finished.isCompleted) task.finished.complete();
        await task.controller.close();
      }
    });

    service.start();
    await pumpEventQueue();
    expect(timers, hasLength(1));
    expect(timers.single.duration, const Duration(minutes: 10));
    expect(tasks, hasLength(1));

    tasks.first.finished.complete();
    await tasks.first.controller.close();
    await pumpEventQueue();

    timers.single.fire(timers.single.duration);
    await pumpEventQueue();
    expect(tasks, hasLength(2));

    service.stop();
    expect(timers.single.cancelled, isTrue);
  });
}
