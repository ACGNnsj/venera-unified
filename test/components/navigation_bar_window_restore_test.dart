import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/navigation_bar.dart';

void main() {
  testWidgets(
    'NaviPane snaps on window restore/maximize while animating normal resizes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);

      const contentKey = ValueKey('content');
      final minimized = ValueNotifier(false);
      addTearDown(minimized.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<bool>(
            valueListenable: minimized,
            builder: (context, isMinimized, child) {
              final data = MediaQuery.of(context);
              return MediaQuery(
                data: isMinimized
                    ? data.copyWith(size: const Size(140, 20))
                    : data,
                child: child!,
              );
            },
            child: NaviPane(
              paneItems: [
                PaneItemEntry(
                  label: 'Library',
                  icon: Icons.book_outlined,
                  activeIcon: Icons.book,
                ),
              ],
              paneActions: const [],
              pageBuilder: (_) => const SizedBox.expand(key: contentKey),
              observer: NaviObserver(),
              navigatorKey: GlobalKey<NavigatorState>(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final pane = tester.state<NaviPaneState>(find.byType(NaviPane));
      double contentLeft() => tester.getTopLeft(find.byKey(contentKey)).dx;

      for (final maximize in [false, true]) {
        final before = contentLeft();
        pane.onWindowMinimize();
        minimized.value = true;
        await tester.pumpAndSettle();
        expect(contentLeft(), before);

        minimized.value = false;
        tester.view.physicalSize = Size(maximize ? 1440 : 880, 900);
        if (maximize) {
          pane.onWindowMaximize();
        } else {
          pane.onWindowRestore();
        }
        await tester.pump();
        expect(pane.controller.isAnimating, isFalse);
        expect(pane.controller.value, maximize ? 3.0 : 2.0);
      }

      tester.view.physicalSize = const Size(880, 900);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(pane.controller.isAnimating, isTrue);
      await tester.pumpAndSettle();
      expect(pane.controller.value, 2.0);
    },
  );
}
