import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/sync/data_sync_commit.dart';
import 'package:venera_unified/features/sync/data_sync_content.dart';
import 'package:venera_unified/features/sync/data_sync_operation.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/foundation/sync_configuration.dart';
import 'package:venera_unified/foundation/sync_preference_store.dart';

import '../../support/data_sync_fixture.dart';

void main() {
  test(
    'exit joins accepted upload and queued download while refusing new work',
    () async {
      final upload = Completer<Res<bool>>();
      final download = Completer<Res<bool>>();
      var downloads = 0;
      final f = SyncTestFixture();
      addTearDown(f.disposeController);
      f.transfer.onUpload = () => upload.future;
      f.transfer.onDownload = () {
        downloads++;
        return download.future;
      };
      final first = f.controller.uploadData();
      final second = f.controller.downloadData();
      final preparing = f.controller.prepareForExit();
      expect(identical(preparing, f.controller.prepareForExit()), isTrue);
      var ready = false;
      final releaseFuture = preparing.then((release) {
        ready = true;
        return release;
      });
      expect((await f.controller.uploadData()).error, isTrue);
      expect((await f.controller.downloadData()).error, isTrue);
      upload.complete(const Res(true));
      await first;
      await pumpEventQueue();
      expect(downloads, 1);
      expect(ready, isFalse);
      download.complete(const Res(false));
      await second;
      final release = await releaseFuture;
      expect(ready, isTrue);
      expect((await f.controller.downloadData()).error, isTrue);
      release();
      expect((await f.controller.downloadData()).success, isTrue);
    },
  );

  test('accepted configuration can complete its required transfer behind exit barrier', () async {
    final upload = Completer<Res<bool>>();
    var uploads = 0;
    final f = SyncTestFixture();
    addTearDown(f.disposeController);
    f.transfer.onUpload = () {
      uploads++;
      return uploads == 1 ? upload.future : Future.value(const Res(true));
    };
    final first = f.controller.uploadData();
    final configuration = f.controller.configure(
      config: ['https://new.example/dav', 'u', 'p'],
      excludedFields: '',
      syncMode: DataSyncMode.scheduled,
      minutes: 30,
      initialUpload: true,
    );
    final preparing = f.controller.prepareForExit();
    final rejected = await f.controller.configure(
      config: [],
      excludedFields: '',
      syncMode: DataSyncMode.manual,
      minutes: 30,
      initialUpload: false,
    );
    expect(rejected.error, isTrue);
    upload.complete(const Res(true));
    await first;
    expect((await configuration).success, isTrue);
    final release = await preparing;
    expect(uploads, 2);
    release();
  });

  test(
    'failed exit persistence releases admissions so preparation can retry',
    () async {
      var writes = 0;
      final f = SyncTestFixture(
        persistImplicit: () async {
          if (++writes == 1) throw StateError('save failed');
        },
      );
      addTearDown(f.disposeController);
      await expectLater(f.controller.prepareForExit(), throwsStateError);
      expect((await f.controller.uploadData()).success, isTrue);
      final release = await f.controller.prepareForExit();
      release();
    },
  );

  test('old release cannot unlock a newer exit preparation', () async {
    final f = SyncTestFixture();
    addTearDown(f.disposeController);
    final old = await f.controller.prepareForExit();
    old();
    final current = await f.controller.prepareForExit();
    old();
    expect((await f.controller.uploadData()).error, isTrue);
    current();
    current();
    expect((await f.controller.uploadData()).success, isTrue);
  });

  test(
    'exit grace timeout cancels stalled transfer and skips queued work',
    () async {
      final upload = Completer<Res<bool>>();
      var downloads = 0;
      Duration? timerDuration;
      void Function()? fireTimer;
      var timerCancelled = false;
      final f = SyncTestFixture(
        createTimer: (duration, callback) {
          timerDuration = duration;
          fireTimer = callback;
          return _ManualTimer(() => timerCancelled = true);
        },
      );
      addTearDown(f.disposeController);
      f.transfer.onUpload = () {
        f.transfer.lastUploadScope!.whenCancelled.then((_) {
          if (!upload.isCompleted) {
            upload.complete(const Res.error('cancelled'));
          }
        });
        return upload.future;
      };
      f.transfer.onDownload = () async {
        downloads++;
        return const Res(false);
      };

      final first = f.controller.uploadData();
      final second = f.controller.downloadData();
      final preparing = f.controller.prepareForExit();
      await pumpEventQueue();
      expect(timerDuration, const Duration(seconds: 15));
      expect(fireTimer, isNotNull);

      fireTimer!();
      expect(f.transfer.lastUploadScope!.isCancelled, isTrue);
      expect((await first).error, isTrue);
      expect((await second).error, isTrue);
      final release = await preparing;
      expect(downloads, 0);
      expect(timerCancelled, isTrue);

      release();
      expect((await f.controller.downloadData()).success, isTrue);
      expect(downloads, 1);
    },
  );

  test(
    'exit grace timeout cancels stalled transfer behind accepted configuration',
    () async {
      final upload = Completer<Res<bool>>();
      var uploads = 0;
      void Function()? fireTimer;
      final f = SyncTestFixture(
        createTimer: (duration, callback) {
          fireTimer = callback;
          return _ManualTimer(() {});
        },
      );
      addTearDown(f.disposeController);
      f.transfer.onUpload = () {
        uploads++;
        if (uploads == 1) {
          f.transfer.lastUploadScope!.whenCancelled.then((_) {
            if (!upload.isCompleted) {
              upload.complete(const Res.error('cancelled'));
            }
          });
          return upload.future;
        }
        return Future.value(const Res(true));
      };

      final first = f.controller.uploadData();
      final configuration = f.controller.configure(
        config: ['https://new.example/dav', 'u', 'p'],
        excludedFields: '',
        syncMode: DataSyncMode.scheduled,
        minutes: 30,
        initialUpload: true,
      );
      final preparing = f.controller.prepareForExit();
      await pumpEventQueue();
      expect(fireTimer, isNotNull);

      fireTimer!();
      expect(f.transfer.lastUploadScope!.isCancelled, isTrue);
      expect((await first).error, isTrue);
      expect((await configuration).error, isTrue);
      final release = await preparing;
      expect(uploads, 1);
      release();
    },
  );

  test(
    'exit grace timeout during intent persistence skips starting remote work',
    () async {
      final persistGate = Completer<void>();
      var persistCalls = 0;
      var uploads = 0;
      void Function()? fireTimer;
      final f = SyncTestFixture(
        persistImplicit: () {
          persistCalls++;
          if (persistCalls == 1) return persistGate.future;
          return Future<void>.value();
        },
        createTimer: (duration, callback) {
          fireTimer = callback;
          return _ManualTimer(() {});
        },
      );
      addTearDown(f.disposeController);
      f.transfer.onUpload = () async {
        uploads++;
        return const Res(true);
      };

      final first = f.controller.uploadData();
      await pumpEventQueue();
      expect(persistCalls, 1);
      expect(uploads, 0);

      final preparing = f.controller.prepareForExit();
      await pumpEventQueue();
      expect(fireTimer, isNotNull);

      fireTimer!();
      persistGate.complete();
      expect((await first).error, isTrue);
      final release = await preparing;
      expect(uploads, 0);

      release();
      expect((await f.controller.uploadData()).success, isTrue);
      expect(uploads, 1);
    },
  );

  test('exit grace timeout during content prepare acknowledges journal and preserves pending state', () async {
    final prepareGate = Completer<void>();
    final content = _GatedSyncContent(prepareGate);
    final settings = <String, dynamic>{
      'webdav': ['https://example.com/dav', 'user', 'password'],
    };
    final implicit = <String, dynamic>{
      'webdavSyncMode': 'manual',
      'webdavSyncPending': true,
    };
    final preferences = SyncPreferenceStore(
      readSetting: (key) => settings[key],
      writeSetting: (key, value) => settings[key] = value,
      implicitData: () => implicit,
    );
    var uploads = 0;
    void Function()? fireTimer;
    final f = SyncTestFixture(
      preferences: preferences,
      content: content,
      createTimer: (duration, callback) {
        fireTimer = callback;
        return _ManualTimer(() {});
      },
    );
    addTearDown(f.disposeController);
    f.transfer.onUpload = () async {
      uploads++;
      return const Res(true);
    };

    final first = f.controller.uploadData();
    await pumpEventQueue();
    expect(content.preparedIds, hasLength(1));
    expect(uploads, 0);

    final preparing = f.controller.prepareForExit();
    await pumpEventQueue();
    expect(fireTimer, isNotNull);

    fireTimer!();
    prepareGate.complete();
    expect((await first).error, isTrue);
    final release = await preparing;

    expect(uploads, 0);
    expect(content.acknowledgedIds, content.preparedIds);
    expect(preferences.pendingOperation, isNull);
    expect(preferences.pending, isTrue);
    release();
  });
}

class _GatedSyncContent implements DataSyncContent {
  _GatedSyncContent(this._prepareGate);

  final Completer<void> _prepareGate;
  final preparedIds = <String>[];
  final acknowledgedIds = <String>[];

  @override
  Future<void> acknowledge(String operationId) async {
    acknowledgedIds.add(operationId);
  }

  @override
  Future<void> close() async {}

  @override
  Future<DataSyncContentState> finish(
    DataSyncOperation operation,
    DataSyncCommitState state,
  ) async => DataSyncContentState.clean;

  @override
  Future<DataSyncContentState> inspect(
    List<String> connection,
    String excludedFields,
  ) async => DataSyncContentState.changed;

  @override
  Future<void> prepare(
    DataSyncOperation operation, {
    required bool automatic,
  }) async {
    preparedIds.add(operation.id);
    await _prepareGate.future;
  }

  @override
  Future<bool> recover(DataSyncOperation? activeOperation) async => false;
}

class _ManualTimer implements Timer {
  _ManualTimer(this._onCancel);

  final void Function() _onCancel;
  bool _active = true;

  @override
  void cancel() {
    _active = false;
    _onCancel();
  }

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}
