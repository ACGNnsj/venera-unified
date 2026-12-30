import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/navigation_bar.dart';

void main() {
  Future<void> pumpFourItems(WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    var currentPage = 0;
    final navigatorKey = GlobalKey<NavigatorState>();
    final observer = NaviObserver();
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return NaviPane(
              navigatorKey: navigatorKey,
              observer: observer,
              initialPage: currentPage,
              onPageChanged: (index) => setState(() => currentPage = index),
              paneItems: [
                PaneItemEntry(
                  label: 'Home',
                  icon: Icons.home_outlined,
                  activeIcon: Icons.home,
                ),
                PaneItemEntry(
                  label: 'Explore',
                  icon: Icons.explore_outlined,
                  activeIcon: Icons.explore,
                ),
                PaneItemEntry(
                  label: 'Favorites',
                  icon: Icons.favorite_outline,
                  activeIcon: Icons.favorite,
                ),
                PaneItemEntry(
                  label: 'Local',
                  icon: Icons.folder_outlined,
                  activeIcon: Icons.folder,
                ),
              ],
              paneActions: const [],
              pageBuilder: (index) => Center(child: Text('Page $index')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'holding a bottom tab gives feedback once per tooltip without navigating',
    (tester) async {
      await pumpFourItems(tester);
      final haptics = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final tab = find.byTooltip('Explore').hitTestable();
      final label = find.text('Explore', findRichText: true);
      final feedback = defaultTargetPlatform == TargetPlatform.iOS
          ? 'HapticFeedbackType.heavyImpact'
          : null;
      await tester.drag(tab, const Offset(60, 0));
      await tester.pumpAndSettle();
      expect(haptics, isEmpty);
      expect(label, findsNothing);

      await tester.longPress(tab);
      await tester.pumpAndSettle();
      expect(label, findsOneWidget);
      expect(haptics, [feedback]);
      await tester.longPress(tab);
      await tester.pumpAndSettle();
      expect(haptics, [feedback]);
      expect(find.text('Page 0'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(label, findsNothing);
      await tester.longPress(tab);
      await tester.pumpAndSettle();
      expect(haptics, [feedback, feedback]);
      await tester.tap(tab);
      await tester.pumpAndSettle();
      expect(find.text('Page 1'), findsOneWidget);
      expect(haptics, [feedback, feedback]);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      ...TargetPlatform.values.where((platform) => platform.name == 'ohos'),
    }),
  );
}
