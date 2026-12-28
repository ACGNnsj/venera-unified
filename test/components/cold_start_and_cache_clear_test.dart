import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/loading.dart';
import 'package:venera_unified/components/navigation_bar.dart';

void main() {
  testWidgets('DelayedProgressIndicator defers spinner until delay elapses', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DelayedProgressIndicator(delay: Duration(milliseconds: 200)),
      ),
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pump(const Duration(milliseconds: 199));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('DelayedProgressIndicator shows immediately when delay is zero', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: DelayedProgressIndicator(delay: Duration.zero)),
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('NaviPane snaps to desktop breakpoint on cold start', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final observer = NaviObserver();
    final navKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: NaviPane(
          initialPage: 0,
          observer: observer,
          navigatorKey: navKey,
          paneItems: [
            PaneItemEntry(
              label: 'Home',
              icon: Icons.home_outlined,
              activeIcon: Icons.home,
            ),
            PaneItemEntry(
              label: 'Favorites',
              icon: Icons.favorite_outline,
              activeIcon: Icons.favorite,
            ),
          ],
          paneActions: const [],
          onPageChanged: (_) {},
          pageBuilder: (index) =>
              Center(key: ValueKey('page-$index'), child: Text('Page $index')),
        ),
      ),
    );

    final state = tester.state<NaviPaneState>(find.byType(NaviPane));
    expect(state.controller.isAnimating, isFalse);
    expect(state.controller.value, 3.0);
    expect(find.byKey(const ValueKey('navi-main-expanded')), findsOneWidget);
  });
}
