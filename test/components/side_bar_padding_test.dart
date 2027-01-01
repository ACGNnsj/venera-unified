import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/side_bar.dart';

void main() {
  testWidgets(
    'showSideBar with addBottomPadding false omits bottom safe-area but keeps viewInsets',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.view.padding = const FakeViewPadding(bottom: 34);
      tester.view.viewInsets = const FakeViewPadding(bottom: 0);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showSideBar(
                    context,
                    const SizedBox.expand(key: ValueKey('sidebar-content')),
                    width: 400,
                    addBottomPadding: false,
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // System bottom inset (34) is omitted when addBottomPadding is false.
      expect(
        tester.getRect(find.byKey(const ValueKey('sidebar-content'))).bottom,
        800,
      );

      // Keyboard viewInsets (300) is still respected so inputs stay visible.
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const ValueKey('sidebar-content'))).bottom,
        500,
      );
    },
  );
}
