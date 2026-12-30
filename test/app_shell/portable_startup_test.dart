import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera_unified/app_shell/portable_startup.dart';
import 'package:venera_unified/features/settings/portable_mode_setting.dart';
import 'package:venera_unified/foundation/portable_storage.dart';

void main() {
  late Directory tempRoot;
  late Directory appDir;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('portable_startup_test_');
    appDir = Directory(p.join(tempRoot.path, 'app'))..createSync();
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  testWidgets('PortableStartupPage lets user fall back to system data', (
    tester,
  ) async {
    final storage = PortableStorage(appDir);
    bool? choice;

    await tester.pumpWidget(
      MaterialApp(
        home: PortableStartupPage(
          storage: storage,
          error: PortableFailure.unsafeDirectory,
          onChoice: (value) => choice = value,
        ),
      ),
    );

    expect(find.text('Portable mode'), findsOneWidget);
    expect(find.text('Use system data'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('Use system data'));
    await tester.pump();
    expect(choice, isFalse);
  });

  testWidgets('PortableStartupPage hides system fallback when busy', (
    tester,
  ) async {
    final storage = PortableStorage(appDir);

    await tester.pumpWidget(
      MaterialApp(
        home: PortableStartupPage(
          storage: storage,
          error: PortableFailure.busy,
          allowSystem: false,
          onChoice: (_) {},
        ),
      ),
    );

    expect(find.text('Use system data'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets(
    'PortableModeSetting switches between fresh portable and disabled',
    (tester) async {
      final storage = PortableStorage(appDir);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PortableModeSetting(storage: storage)),
        ),
      );

      expect(find.text('Portable mode'), findsOneWidget);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();

      expect(find.text('Start fresh'), findsOneWidget);
      expect(find.text('Copy existing data'), findsOneWidget);

      await tester.tap(find.text('Start fresh'));
      await tester.pumpAndSettle();
      expect(storage.mode, PortableMode.enabled);

      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(storage.mode, PortableMode.disabled);
    },
  );
}
