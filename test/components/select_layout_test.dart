import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/select.dart';
import 'package:venera_unified/foundation/harmonyos.dart';
import 'package:venera_unified/foundation/dialog_layout.dart';

import '../support/ui_regression_capture.dart';

void _ignoreTap(int _) {}

Widget _buildMenuBody(BuildContext context, ValueChanged<String> _) =>
    const SizedBox(key: ValueKey('custom-menu-body'), child: Text('Menu body'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadUiRegressionFonts);
  setUp(() => HarmonyOS.debugIsCurrent = true);
  tearDown(() => HarmonyOS.debugIsCurrent = null);

  for (final scenario in [
    (size: const Size(375, 667), width: 343.0, scale: 1.0, dark: false),
    (size: const Size(375, 667), width: 343.0, scale: 3.2, dark: true),
    (size: const Size(667, 375), width: 140.0, scale: 2.0, dark: true),
    (size: const Size(1024, 768), width: 400.0, scale: 1.0, dark: false),
  ]) {
    for (final longName in [false, true]) {
      testWidgets(
        'selector fits its local width and aligns its arrow at $scenario, long=$longName',
        (tester) async {
          tester.view.physicalSize = scenario.size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final boundary = GlobalKey();
          final label = longName
              ? 'Reading / A folder with a very long name'
              : 'Reading';
          await tester.pumpWidget(
            RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: ThemeData(
                  brightness: scenario.dark
                      ? Brightness.dark
                      : Brightness.light,
                  fontFamily: uiRegressionFont,
                ),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(scenario.scale),
                    disableAnimations: true,
                  ),
                  child: child!,
                ),
                home: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: scenario.width,
                      child: Select(
                        current: label,
                        values: [label],
                        minWidth: 112,
                        menuBuilder: (_, _) => const SizedBox(),
                        onTap: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final selector = tester.getRect(find.byType(Select));
          final arrow = tester.getRect(find.byIcon(Icons.arrow_drop_down));
          final text = tester.getRect(find.text(label));
          expect(selector.width, scenario.width);
          expect(selector.height, greaterThanOrEqualTo(48));
          expect(text.overlaps(arrow), isFalse);
          expect(text.left, greaterThanOrEqualTo(selector.left));
          expect(arrow.right, closeTo(selector.right - 13, 1));
          await captureUiRegression(
            tester,
            boundary,
            'select-${scenario.size.width.toInt()}-${scenario.width.toInt()}-${scenario.scale}-$longName',
          );
        },
      );
    }
  }

  testWidgets(
    'a loose selector keeps its natural width beside another control',
    (tester) async {
      HarmonyOS.debugIsCurrent = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                Select(current: 'One', values: const ['One'], onTap: (_) {}),
                const SizedBox(width: 16),
                const Text('Another control'),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final selector = tester.getRect(find.byType(Select));
      final other = tester.getRect(find.text('Another control'));
      expect(selector.right, lessThan(other.left));
      expect(selector.width, lessThan(200));
    },
  );

  for (final alert in [false, true]) {
    for (final scenario in [
      (size: const Size(375, 667), scale: 1.0),
      (size: const Size(667, 375), scale: 2.0),
      (size: const Size(1024, 768), scale: 3.2),
    ]) {
      testWidgets(
        'selector measures and changes in an intrinsic dialog; alert=$alert, $scenario',
        (tester) async {
          tester.view.physicalSize = scenario.size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          const values = ['Reading / A folder with a very long name', 'Other'];
          var selected = values.first;
          await tester.pumpWidget(
            MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: TextScaler.linear(scenario.scale),
                  disableAnimations: true,
                ),
                child: child!,
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (_) => StatefulBuilder(
                        builder: (context, setState) {
                          final content = Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Select(
                                current: selected,
                                values: values,
                                onTap: (index) =>
                                    setState(() => selected = values[index]),
                              ),
                            ],
                          );
                          return alert
                              ? AlertDialog(content: content)
                              : ContentDialog(
                                  content: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: content,
                                  ),
                                );
                        },
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('Open'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          final selector = tester.getRect(find.byType(Select));
          final dialog = tester.getRect(find.byType(Dialog));
          final arrow = tester.getRect(find.byIcon(Icons.arrow_drop_down));
          final label = tester.getRect(find.text(selected));
          expect(selector.left, greaterThanOrEqualTo(dialog.left));
          expect(selector.right, lessThanOrEqualTo(dialog.right));
          expect(label.overlaps(arrow), isFalse);
          expect(arrow.right, closeTo(selector.right - 13, 1));

          await tester.tap(find.byType(Select));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Other'));
          await tester.pumpAndSettle();
          expect(selected, 'Other');
          expect(find.text('Other'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets(
    'custom menu uses dialog insets and follows a keyboard opening after it',
    (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 34);
      tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 34);
      tester.view.viewInsets = FakeViewPadding.zero;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            fontFamily: uiRegressionFont,
            dialogTheme: appDialogTheme(),
          ),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: const Scaffold(
            body: Center(
              child: SizedBox(
                width: 160,
                child: Select(
                  current: 'Folder',
                  values: ['Folder'],
                  onTap: _ignoreTap,
                  menuBuilder: _buildMenuBody,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(Select));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      const menuKey = ValueKey('custom-menu-body');
      var rect = tester.getRect(find.byKey(menuKey));
      // 360 - 16*2 (mobile dialog inset) - 8*2 (content padding) = 312.
      expect(rect.width, closeTo(312, 0.5));
      // min(480, 640 * 0.6) fits inside the no-keyboard dialog.
      expect(rect.height, closeTo(384, 0.5));

      // The engine moves the gesture inset into viewInsets for the keyboard.
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      rect = tester.getRect(find.byKey(menuKey));
      expect(rect.width, closeTo(312, 0.5));
      // 640 - 300 keyboard - 24 status bar - 24*2 dialog inset - 8*2
      // content padding = 252dp available for the menu body.
      expect(rect.height, closeTo(252, 0.5));
      expect(rect.bottom, lessThanOrEqualTo(640 - 300 - 24 - 8 + 0.01));
    },
  );
}
