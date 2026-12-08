import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/message.dart';

import '../support/ui_regression_capture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadUiRegressionFonts);

  testWidgets('a tall provider form keeps the save action on screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(393, 851);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var saved = false;
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          fontFamily: uiRegressionFont,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showDialog(
                  context: context,
                  builder: (_) => ContentDialog(
                    title: 'Add provider',
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const TextField(
                          decoration: InputDecoration(
                            labelText: 'Provider name',
                          ),
                        ),
                        const TextField(
                          decoration: InputDecoration(labelText: 'API URL'),
                        ),
                        const TextField(
                          decoration: InputDecoration(labelText: 'API key'),
                        ),
                        const TextField(
                          decoration: InputDecoration(labelText: 'Model'),
                        ),
                        for (var i = 0; i < 30; i++)
                          ActionChip(
                            label: Text('vendor/model-$i'),
                            onPressed: () {},
                          ),
                      ],
                    ),
                    actions: [
                      Button.filled(
                        onPressed: () => saved = true,
                        child: const Text('Save'),
                      ),
                    ],
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final save = find.text('Save');
    expect(save, findsOneWidget);
    final rect = tester.getRect(save);
    expect(
      rect.bottom,
      lessThanOrEqualTo(851),
      reason: 'the save action must stay inside the screen',
    );
    await tester.tap(save);
    expect(saved, isTrue);
  });
}
