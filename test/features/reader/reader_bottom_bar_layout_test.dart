import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/bottom_actions.dart';
import 'package:venera_unified/features/reader/image_favorite_controller.dart';
import 'package:venera_unified/features/reader/platform_effects_controller.dart';
import 'package:venera_unified/features/reader/progress_bar.dart';

void _setViewport(
  WidgetTester tester,
  Size size, {
  EdgeInsets padding = EdgeInsets.zero,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  FakeViewPadding fake(EdgeInsets e) => FakeViewPadding(
    left: e.left,
    top: e.top,
    right: e.right,
    bottom: e.bottom,
  );
  tester.view.padding = fake(padding);
  tester.view.viewPadding = fake(padding);
  addTearDown(tester.view.reset);
}

int _shareCount = 0;

List<Widget> _sevenActions(BuildContext context) => buildReaderBottomActions(
  context,
  imageFavoriteStatus: ReaderImageFavoriteStatus.uncollected,
  onCollect: () {},
  onFullscreen: () {},
  orientation: ReaderOrientation.system,
  brightnessEnabled: false,
  onBrightness: () {},
  automaticReading: ReaderAutomaticReadingAction(
    tooltip: 'Automatic reading',
    active: false,
    playing: false,
    onPressed: () {},
  ),
  onChapters: () {},
  onSave: () {},
  onShare: () => _shareCount++,
);

Widget _bar({
  required Size size,
  double textScale = 1,
  bool compact = false,
  int maxPage = 0,
  String? label,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Builder(
      builder: (context) {
        return Scaffold(
          body: ReaderBottomBar(
            label: label,
            actions: _sevenActions(context),
            page: 0,
            maxPage: maxPage,
            reversed: false,
            isOpen: true,
            onPageChanged: (_) {},
            onPrevious: () {},
            onNext: () {},
            compact: compact,
          ),
        );
      },
    ),
  );
}

void main() {
  setUp(() => _shareCount = 0);

  group('reader bottom bar layout regressions', () {
    testWidgets('7 buttons fit 320x568 split screen with 48dp touch targets', (
      tester,
    ) async {
      _setViewport(tester, const Size(320, 568));
      await tester.pumpWidget(_bar(size: const Size(320, 568)));
      await tester.pump();
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      for (final button in find.byType(IconButton).evaluate()) {
        final box = button.renderObject as RenderBox;
        expect(box.size.width, greaterThanOrEqualTo(48));
      }
      await tester.scrollUntilVisible(
        find.byIcon(Icons.share),
        40,
        scrollable: find.byType(Scrollable),
      );
      await tester.tap(find.byIcon(Icons.share));
      expect(_shareCount, 1);
    });

    testWidgets('7 buttons stay evenly distributed on 360x640 phones', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(_bar(size: const Size(360, 640)));
      await tester.pump();
      expect(find.byType(SingleChildScrollView), findsNothing);
    });

    testWidgets(
      'compact landscape bar honors cutouts without vertical overflow',
      (tester) async {
        _setViewport(
          tester,
          const Size(844, 390),
          padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 20),
        );
        await tester.pumpWidget(
          _bar(size: const Size(844, 390), compact: true, maxPage: 10),
        );
        await tester.pump();
        expect(
          tester.getTopLeft(find.byType(IconButton).first).dx,
          greaterThanOrEqualTo(44),
        );
        expect(
          tester.getTopRight(find.byType(IconButton).last).dx,
          lessThanOrEqualTo(800),
        );
      },
    );

    testWidgets('large text switches to actions-only without overflow', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _bar(
          size: const Size(360, 640),
          textScale: 2.0,
          maxPage: 10,
          label: 'A very long localized chapter title',
        ),
      );
      await tester.pump();
      expect(find.text('A very long localized chapter title'), findsNothing);
    });
  });
}
