// ignore_for_file: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/app_runtime/sync_window_binding.dart';
import 'package:venera_unified/components/window_frame.dart';
import 'package:window_manager/legacy.dart';

import '../support/data_sync_fixture.dart';

void main() {
  late SyncTestFixture fixture;
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    fixture = SyncTestFixture();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => false,
        );
  });

  tearDown(() {
    fixture.disposeController();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null);
  });

  testWidgets(
    'reports granular pre-close stages in order during window close',
    (tester) async {
      var exits = 0;
      final stages = <String?>[];
      Future<VoidCallback> prepare() async => () {};

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => WindowFrame(
            SyncWindowBinding(
              controller: fixture.controller,
              waitForHistoryWrites: () async {},
              closeStartupUpdates: () async {},
              prepareInteractive: prepare,
              prepareFollowUpdates: prepare,
              prepareWebDavLibrary: prepare,
              prepareImports: prepare,
              prepareDownloads: prepare,
              prepareImages: prepare,
              onClosingStageChanged: stages.add,
              child: child!,
            ),
            onExit: () => exits++,
          ),
          home: const Scaffold(),
        ),
      );

      (tester.state(find.byType(WindowFrame)) as WindowListener)
          .onWindowClose();
      await tester.pump();
      await tester.pump();

      expect(exits, 1);
      expect(stages, [
        'startup updates',
        'interactive bindings',
        'follow updates',
        'webdav library',
        'local imports',
        'downloads',
        'image loading',
        'history writes',
        'sync preparation',
      ]);
    },
  );

  testWidgets(
    'clears closing stage to null when a pre-close preparation stage fails',
    (tester) async {
      var exits = 0;
      var releasedInteractive = 0;
      final stages = <String?>[];
      final failure = StateError('follow update shutdown failed');
      Future<VoidCallback> prepare() async => () {};

      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => WindowFrame(
            SyncWindowBinding(
              controller: fixture.controller,
              waitForHistoryWrites: () async {},
              closeStartupUpdates: () async {},
              prepareInteractive: () async =>
                  () => releasedInteractive++,
              prepareFollowUpdates: () async => throw failure,
              prepareWebDavLibrary: prepare,
              prepareImports: prepare,
              prepareDownloads: prepare,
              prepareImages: prepare,
              onClosingStageChanged: stages.add,
              child: child!,
            ),
            onExit: () => exits++,
          ),
          home: const Scaffold(),
        ),
      );

      (tester.state(find.byType(WindowFrame)) as WindowListener)
          .onWindowClose();
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), same(failure));
      expect(exits, 0);
      expect(releasedInteractive, 1);
      expect(stages, [
        'startup updates',
        'interactive bindings',
        'follow updates',
        null,
      ]);
    },
  );
}
