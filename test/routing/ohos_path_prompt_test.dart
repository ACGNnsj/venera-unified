import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/routing/ohos_path_prompt.dart';

import '../support/ui_regression_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadUiRegressionFonts);

  test(
    'missing root navigator returns a failed Future instead of throwing synchronously',
    () async {
      late Future<String?> pending;
      expect(
        () => pending = showOhosPathPrompt(
          title: 'Choose archive path',
          hint: 'Absolute archive path',
        ),
        returnsNormally,
      );
      await expectLater(pending, throwsA(anything));
    },
  );

  testWidgets(
    'path prompt scrolls above the keyboard with large text and keeps actions usable',
    (tester) async {
      tester.view.physicalSize = const Size(393, 420);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 34);
      tester.view.viewInsets = const FakeViewPadding(bottom: 180);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: appNavigation.rootNavigatorKey,
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: uiRegressionFont),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2.5),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const Scaffold(body: SizedBox.expand()),
        ),
      );

      final pending = showOhosPathPrompt(
        title: 'Choose archive path',
        hint: 'Absolute archive path',
        initialValue: '/storage/Users/currentUser/Documents/archive.cbz',
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final alert = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(alert.scrollable, isTrue);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(FilledButton), findsOneWidget);
      final cancel = tester.getRect(find.byType(TextButton));
      expect(cancel.bottom, lessThanOrEqualTo(420 - 180 + 0.01));

      await tester.tap(find.byType(TextButton));
      await tester.pumpAndSettle();
      expect(await pending, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'path prompt returns trimmed edits and maps empty input to null',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: appNavigation.rootNavigatorKey,
          home: const Scaffold(body: SizedBox.expand()),
        ),
      );

      final edited = showOhosPathPrompt(
        title: 'Choose archive path',
        hint: 'Absolute archive path',
        initialValue: '/old/path',
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  /new/path.cbz  ');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(await edited, '/new/path.cbz');

      final empty = showOhosPathPrompt(
        title: 'Choose archive path',
        hint: 'Absolute archive path',
        initialValue: '   ',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
      expect(await empty, isNull);
      expect(tester.takeException(), isNull);
    },
  );
}
