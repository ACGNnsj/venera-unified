import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/settings/crash_history_page.dart';
import 'package:venera_unified/foundation/session_guard.dart';

void main() {
  tearDown(SessionGuard.dispose);

  testWidgets('CrashHistoryPage shows empty state when no crashes recorded', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('crash-page-empty-');
    addTearDown(() => dir.deleteSync(recursive: true));

    await tester.runAsync(() async {
      await SessionGuard.start(
        dataPath: dir.path,
        version: '1.22.5',
        platform: 'linux',
        nativeExitLoader: ({bool withTrace = false, int? expectedAt}) async =>
            null,
      );
      SessionGuard.setForeground(false);
    });

    await tester.pumpWidget(const MaterialApp(home: CrashHistoryPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Crashes & unexpected exits'), findsOneWidget);
    expect(
      find.text('No crashes or unexpected exits recorded'),
      findsOneWidget,
    );
    expect(find.text('Detailed diagnostics'), findsOneWidget);
  });

  testWidgets('CrashHistoryPage lists archived crash and opens report dialog', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('crash-page-list-');
    addTearDown(() => dir.deleteSync(recursive: true));

    var clockMs = 1700000000000;
    DateTime nextClock() =>
        DateTime.fromMillisecondsSinceEpoch(clockMs += 5000);

    await tester.runAsync(() async {
      await SessionGuard.start(
        dataPath: dir.path,
        version: '1.22.5',
        platform: 'linux',
        clock: nextClock,
        nativeExitLoader: ({bool withTrace = false, int? expectedAt}) async =>
            null,
      );
      SessionGuard.recordUnhandledError(
        StateError('boom token=secret_value'),
        StackTrace.current,
      );
      await SessionGuard.start(
        dataPath: dir.path,
        version: '1.22.5',
        platform: 'linux',
        clock: nextClock,
        nativeExitLoader: ({bool withTrace = false, int? expectedAt}) async =>
            null,
      );
      SessionGuard.setForeground(false);
    });

    await tester.pumpWidget(const MaterialApp(home: CrashHistoryPage()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Unhandled exception'), findsOneWidget);
    await tester.tap(find.text('Unhandled exception'));
    await tester.pumpAndSettle();

    expect(find.text('Copy Report'), findsOneWidget);
    expect(find.textContaining('secret_value'), findsNothing);
    expect(find.textContaining('<hidden>'), findsOneWidget);
  });
}
