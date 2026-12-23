import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/flyout.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/pop_up_widget.dart';
import 'package:venera_unified/components/select.dart';

import '../support/ui_regression_capture.dart';

Widget _app(
  Widget home, {
  EdgeInsets viewInsets = EdgeInsets.zero,
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets? viewPadding,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: ThemeData(fontFamily: uiRegressionFont),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        viewInsets: viewInsets,
        padding: padding,
        viewPadding: viewPadding ?? padding,
      ),
      child: child!,
    ),
    home: home,
  );
}

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _openDialogButton(Widget dialog) {
  return Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          onPressed: () =>
              showDialog<void>(context: context, builder: (_) => dialog),
          child: const Text('open'),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadUiRegressionFonts);

  testWidgets('ContentDialog sits above the keyboard, not double-lifted', (
    tester,
  ) async {
    await _setSize(tester, const Size(393, 851));
    // ContentDialog reads raw view metrics (a Scaffold body's MediaQuery
    // has its top padding stripped), so the keyboard and safe area must be
    // set on the view as the engine would.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 34);
    tester.view.padding = const FakeViewPadding(top: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      _app(
        _openDialogButton(
          ContentDialog(
            content: const SizedBox(height: 600, child: Text('body')),
            actions: [TextButton(onPressed: () {}, child: const Text('Save'))],
          ),
        ),
        viewInsets: const EdgeInsets.only(bottom: 300),
        padding: const EdgeInsets.only(top: 24),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // The Dialog widget itself fills the padded area, so measure the
    // action label at the bottom of the dialog content instead.
    final rect = tester.getRect(find.text('Save'));
    // The Dialog widget already pads by viewInsets internally; adding the
    // keyboard height again in insetPadding would push the bottom edge to
    // roughly 851 - 600 = 251. Correct bottom is above the keyboard area:
    // 851 - 300 (keyboard) - 24 - 34 (our insetPadding) = 493.
    expect(rect.bottom, lessThanOrEqualTo(851 - 300));
    expect(rect.bottom, greaterThan(400));
    // A Scaffold body has its MediaQuery top padding stripped; the dialog
    // must still keep the raw 24dp status-bar inset (24 + our 24 margin).
    final bodyRect = tester.getRect(find.text('body'));
    expect(bodyRect.top, greaterThanOrEqualTo(48 - 0.01));
  });

  testWidgets('ContentDialog stays within narrow screen and wraps actions', (
    tester,
  ) async {
    await _setSize(tester, const Size(360, 640));
    await tester.pumpWidget(
      _app(
        _openDialogButton(
          ContentDialog(
            content: const Text('short'),
            actions: [
              TextButton(
                onPressed: () {},
                child: const Text('Long action one'),
              ),
              TextButton(
                onPressed: () {},
                child: const Text('Long action two'),
              ),
              TextButton(
                onPressed: () {},
                child: const Text('Long action three'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final shortRect = tester.getRect(find.text('short'));
    expect(shortRect.right, lessThanOrEqualTo(360 - 16));
    final barRect = tester.getRect(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(OverflowBar),
      ),
    );
    expect(barRect.width, lessThanOrEqualTo(360 - 32));
    expect(barRect.width, greaterThanOrEqualTo(300));
    expect(barRect.left, greaterThanOrEqualTo(16));
    expect(barRect.right, lessThanOrEqualTo(360 - 16));
    for (final label in [
      'Long action one',
      'Long action two',
      'Long action three',
    ]) {
      final actionRect = tester.getRect(find.text(label));
      expect(actionRect.left, greaterThanOrEqualTo(0));
      expect(actionRect.right, lessThanOrEqualTo(360));
      expect(actionRect.bottom, lessThanOrEqualTo(640));
    }
  });

  testWidgets('PopUpWidgetScaffold reserves full keyboard height fullscreen', (
    tester,
  ) async {
    await _setSize(tester, const Size(393, 851));
    await tester.pumpWidget(
      _app(
        const PopUpWidgetScaffold(
          title: 'Settings',
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Text('bottom-marker'),
          ),
        ),
        viewInsets: const EdgeInsets.only(bottom: 300),
        padding: const EdgeInsets.only(top: 24),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
      ),
    );
    await tester.pump();

    final rect = tester.getRect(find.text('bottom-marker'));
    expect(rect.bottom, lessThanOrEqualTo(851 - 300));
  });

  testWidgets('PopUpWidgetScaffold reserves bottom padding without keyboard', (
    tester,
  ) async {
    await _setSize(tester, const Size(393, 851));
    await tester.pumpWidget(
      _app(
        const PopUpWidgetScaffold(
          title: 'Settings',
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Text('bottom-marker'),
          ),
        ),
        padding: const EdgeInsets.only(bottom: 34),
      ),
    );
    await tester.pump();

    final rect = tester.getRect(find.text('bottom-marker'));
    expect(rect.bottom, lessThanOrEqualTo(851 - 34));
  });

  testWidgets('PopUpWidgetScaffold keeps 5% allowance in popup mode', (
    tester,
  ) async {
    await _setSize(tester, const Size(900, 800));
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showPopUpWidget<void>(
                  context,
                  const PopUpWidgetScaffold(
                    title: 'Settings',
                    body: Align(
                      alignment: Alignment.bottomCenter,
                      child: Text('bottom-marker'),
                    ),
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
        viewInsets: const EdgeInsets.only(bottom: 300),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    // The centered popup bottom is at 40 + 720 = 760. Only the keyboard
    // overlap beyond the popup's bottom 5% gap (40dp) needs a spacer, so
    // the marker lands at 760 - 260 = 500. Reserving the full keyboard
    // height would put it at 460 instead.
    final rect = tester.getRect(find.text('bottom-marker'));
    expect(rect.bottom, closeTo(500, 2));
  });

  testWidgets('PopUpWidget stays fullscreen on landscape phones', (
    tester,
  ) async {
    await _setSize(tester, const Size(800, 360));
    final key = UniqueKey();
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () =>
                    showPopUpWidget<void>(context, SizedBox.expand(key: key)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    // 800-wide landscape phone must not be squeezed into a 500-wide popup.
    expect(tester.getSize(find.byKey(key)).width, 800);
  });

  testWidgets('Select menu widens past a narrow trigger on small screens', (
    tester,
  ) async {
    await _setSize(tester, const Size(360, 640));
    await tester.pumpWidget(
      _app(
        const Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 160,
              child: Select(
                current: 'alpha-value-with-a-rather-long-name',
                values: [
                  'alpha-value-with-a-rather-long-name',
                  'beta-value-with-a-rather-long-name',
                  'gamma-value-with-a-rather-long-name',
                ],
                onTap: _ignoreTap,
              ),
            ),
          ),
        ),
      ),
    );
    final triggerRect = tester.getRect(find.byType(Select));
    await tester.tap(find.byType(Select));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final itemRect = tester.getRect(
      find.text('alpha-value-with-a-rather-long-name').last,
    );
    expect(itemRect.width, greaterThan(triggerRect.width));
    expect(itemRect.width, lessThanOrEqualTo(320));
    expect(itemRect.right, lessThanOrEqualTo(360));
    expect(itemRect.top, greaterThanOrEqualTo(triggerRect.bottom - 2));
  });

  testWidgets('Flyout clamps above the keyboard and inside the screen', (
    tester,
  ) async {
    await _setSize(tester, const Size(360, 640));
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Flyout(
              enableTap: true,
              flyoutBuilder: (_) => const FlyoutContent(
                title: 'FlyoutTitle',
                actions: [],
                content: Text('flyout body'),
              ),
              child: Container(width: 48, height: 48, color: Colors.blue),
            ),
          ),
        ),
        viewInsets: const EdgeInsets.only(bottom: 300),
      ),
    );
    await tester.tap(find.byType(Flyout));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final rect = tester.getRect(find.text('FlyoutTitle'));
    expect(rect.right, lessThanOrEqualTo(360));
    expect(rect.bottom, lessThanOrEqualTo(640 - 300));
  });

  testWidgets(
    'Flyout keeps scrolling content above bottom safe area and keyboard',
    (tester) async {
      await _setSize(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: Flyout(
                enableTap: true,
                flyoutBuilder: (_) => const FlyoutContent(
                  title: 'FlyoutTitle',
                  actions: [],
                  content: SizedBox(
                    height: 800,
                    child: Text('long flyout body'),
                  ),
                ),
                child: Container(width: 48, height: 48, color: Colors.blue),
              ),
            ),
          ),
          viewInsets: const EdgeInsets.only(bottom: 300),
          padding: const EdgeInsets.only(top: 24, bottom: 34),
        ),
      );
      await tester.tap(find.byType(Flyout));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final rect = tester.getRect(find.byType(FlyoutContent));
      expect(rect.top, greaterThanOrEqualTo(24));
      expect(rect.bottom, lessThanOrEqualTo(640 - 300 - 34 + 0.01));
    },
  );

  testWidgets(
    'Flyout scrolls fixed chrome inside a short keyboard-free region',
    (tester) async {
      await _setSize(tester, const Size(800, 360));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Flyout(
                enableTap: true,
                flyoutBuilder: (_) => FlyoutContent(
                  title: 'Clear History',
                  actions: [
                    FilledButton(onPressed: () {}, child: const Text('Clear')),
                  ],
                ),
                child: Container(width: 48, height: 48, color: Colors.blue),
              ),
            ),
          ),
          viewInsets: const EdgeInsets.only(bottom: 250),
          padding: const EdgeInsets.only(top: 24),
        ),
      );
      await tester.tap(find.byType(Flyout));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final panel = tester.getRect(find.byType(FlyoutContent));
      final action = tester.getRect(find.widgetWithText(FilledButton, 'Clear'));
      expect(panel.bottom, lessThanOrEqualTo(360 - 250 + 0.01));
      expect(action.top, greaterThanOrEqualTo(panel.top - 0.01));
      expect(action.bottom, lessThanOrEqualTo(panel.bottom + 0.01));
      expect(
        find.descendant(
          of: find.byType(FlyoutContent),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'Flyout scrolls the whole panel when the region cannot fit its actions',
    (tester) async {
      await _setSize(tester, const Size(800, 360));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: Flyout(
                enableTap: true,
                flyoutBuilder: (_) => FlyoutContent(
                  title: 'Clear History',
                  actions: [
                    FilledButton(onPressed: () {}, child: const Text('Clear')),
                  ],
                ),
                child: Container(width: 48, height: 48, color: Colors.blue),
              ),
            ),
          ),
          viewInsets: const EdgeInsets.only(bottom: 280),
          padding: const EdgeInsets.only(top: 24),
        ),
      );
      await tester.tap(find.byType(Flyout));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final panel = tester.getRect(find.byType(FlyoutContent));
      expect(panel.bottom, lessThanOrEqualTo(360 - 280 + 0.01));
      expect(
        find.descendant(
          of: find.byType(FlyoutContent),
          matching: find.byType(SingleChildScrollView),
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Clear'));
      await tester.pumpAndSettle();
      final action = tester.getRect(find.widgetWithText(FilledButton, 'Clear'));
      expect(action.top, greaterThanOrEqualTo(panel.top - 0.01));
      expect(action.bottom, lessThanOrEqualTo(panel.bottom + 0.01));
    },
  );

  testWidgets('Flyout with wide content stays inside narrow screen', (
    tester,
  ) async {
    await _setSize(tester, const Size(360, 640));
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Flyout(
              enableTap: true,
              flyoutBuilder: (_) => const FlyoutContent(
                title: 'FlyoutTitle',
                actions: [],
                content: SizedBox(
                  width: 400,
                  height: 20,
                  child: Text('wide flyout body'),
                ),
              ),
              child: Container(width: 48, height: 48, color: Colors.blue),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Flyout));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final rect = tester.getRect(find.byType(FlyoutContent));
    expect(rect.right, lessThanOrEqualTo(360));
    expect(rect.left, greaterThanOrEqualTo(0));
  });

  testWidgets('Flyout fits a window narrower than its minimum width', (
    tester,
  ) async {
    await _setSize(tester, const Size(280, 640));
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Flyout(
              enableTap: true,
              flyoutBuilder: (_) => const FlyoutContent(
                title: 'FlyoutTitle',
                actions: [],
                content: SizedBox(
                  width: 400,
                  height: 20,
                  child: Text('wide flyout body'),
                ),
              ),
              child: Container(width: 48, height: 48, color: Colors.blue),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Flyout));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final rect = tester.getRect(find.byType(FlyoutContent));
    expect(rect.right, lessThanOrEqualTo(280));
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.width, lessThanOrEqualTo(280));
  });
}

void _ignoreTap(int index) {}
