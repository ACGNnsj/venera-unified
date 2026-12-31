import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/settings/reader_tap_grid.dart';
import 'package:venera_unified/foundation/tap_grid.dart';

void main() {
  testWidgets(
    'toggling, editing a cell, presets, and last-toolbar guard work cleanly',
    (tester) async {
      final defaultProfile = TapGridProfile.defaults('galleryLeftToRight');
      TapGridProfile? current;

      Widget build() => MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => SingleChildScrollView(
              child: ReaderTapGridSetting(
                profile: current,
                defaultProfile: defaultProfile,
                onEdit: (transform) {
                  final next = transform(current ?? defaultProfile);
                  if (next != null) setState(() => current = next);
                },
              ),
            ),
          ),
        ),
      );

      await tester.pumpWidget(build());
      final toggle = tester.widget<Switch>(
        find.byKey(const ValueKey('tap-grid-enabled')),
      );
      expect(toggle.value, isFalse);

      // Tapping a cell while disabled edits it and enables the grid.
      await tester.tap(find.byKey(const ValueKey('tap-grid-cell-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No action').last);
      await tester.pumpAndSettle();

      expect(current?.enabled, isTrue);
      expect(current?.actions[0], TapGridAction.none);

      // Anti-accidental preset leaves only center cell as toolbar.
      await tester.tap(find.text('Anti-accidental tap preset'));
      await tester.pumpAndSettle();
      expect(current?.encode(), TapGridProfile.antiAccidental().encode());

      // The sole toolbar cell cannot be changed away from toolbar.
      await tester.tap(find.byKey(const ValueKey('tap-grid-cell-4')));
      await tester.pumpAndSettle();
      final prevItem = tester.widget<PopupMenuItem<TapGridAction>>(
        find.ancestor(
          of: find.text('Previous page').last,
          matching: find.byType(PopupMenuItem<TapGridAction>),
        ),
      );
      expect(prevItem.enabled, isFalse);

      // Dismiss popup and restore default grid.
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Restore default grid'));
      await tester.pumpAndSettle();
      expect(current?.encode(), defaultProfile.encode());
    },
  );
}
