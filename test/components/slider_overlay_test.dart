import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/slider_overlay.dart';

void main() {
  testWidgets(
    'Slider.withLocalOverlay mounts a local Overlay inside ListTile',
    (tester) async {
      var value = 2.0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return ListTile(
                  title: const Text('Sample'),
                  subtitle: Slider(
                    value: value,
                    min: 0,
                    max: 10,
                    divisions: 10,
                    label: value.round().toString(),
                    onChanged: (next) => setState(() => value = next),
                  ).withLocalOverlay(),
                );
              },
            ),
          ),
        ),
      );

      final slider = find.byType(Slider);
      expect(slider, findsOneWidget);
      expect(
        find.ancestor(of: slider, matching: find.byType(Overlay)),
        findsAtLeastNWidgets(2),
      );
      expect(
        find.ancestor(of: slider, matching: find.byType(IgnoreBaseline)),
        findsOneWidget,
      );

      await tester.drag(slider, const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(value, greaterThan(2.0));
    },
  );
}
