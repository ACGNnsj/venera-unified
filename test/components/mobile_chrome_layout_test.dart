import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/navigation_bar.dart';
import 'package:venera_unified/foundation/consts.dart';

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

Widget _app(Widget home, {double textScale = 1}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  );
}

Widget _chrome({
  required Widget title,
  List<Widget>? actions,
  bool sliver = false,
}) {
  Widget body(Widget header) => Scaffold(
    body: sliver
        ? CustomScrollView(slivers: [header, const SliverFillRemaining()])
        : header,
  );
  if (sliver) {
    return body(SliverAppbar(title: title, actions: actions));
  }
  return body(Appbar(title: title, actions: actions));
}

Widget _searchBar() => Scaffold(
  body: CustomScrollView(
    slivers: [
      SliverSearchBar(controller: SearchBarController()),
      const SliverFillRemaining(),
    ],
  ),
);

Widget _appSearchBar() => Scaffold(
  body: Column(
    children: [
      AppSearchBar(controller: SearchBarController()),
      const Expanded(child: SizedBox()),
    ],
  ),
);

List<PaneItemEntry> _items(int count, [String prefix = 'Tab']) => List.generate(
  count,
  (i) => PaneItemEntry(
    label: '${prefix}_${i}_VeryLongLocalizedLabel',
    icon: Icons.circle_outlined,
    activeIcon: Icons.circle,
  ),
);

List<PaneActionEntry> _actions(int count) => List.generate(
  count,
  (i) =>
      PaneActionEntry(label: 'Action $i', icon: Icons.more_horiz, onTap: () {}),
);

Widget _naviPane({int tabCount = 5, int actionCount = 3}) => NaviPane(
  paneItems: _items(tabCount, 'VeryLongSection'),
  paneActions: _actions(actionCount),
  pageBuilder: (_) => const SizedBox(),
  observer: NaviObserver(),
  navigatorKey: GlobalKey<NavigatorState>(),
);

void main() {
  group('mobile chrome layout regressions', () {
    testWidgets('app bars honor horizontal cutout insets', (tester) async {
      _setViewport(
        tester,
        const Size(844, 390),
        padding: const EdgeInsets.fromLTRB(44, 0, 44, 20),
      );
      for (final sliver in [false, true]) {
        await tester.pumpWidget(
          _app(
            _chrome(
              sliver: sliver,
              title: const Text('Long localized title for narrow chrome'),
              actions: [
                IconButton(icon: const Icon(Icons.search), onPressed: () {}),
              ],
            ),
          ),
        );
        await tester.pump();
        final title = tester.getTopLeft(
          find.text('Long localized title for narrow chrome'),
        );
        expect(title.dx, greaterThanOrEqualTo(44), reason: 'sliver=$sliver');
        final action = tester.getTopRight(find.byType(IconButton).last).dx;
        expect(action, lessThanOrEqualTo(844 - 44), reason: 'sliver=$sliver');
      }
    });

    testWidgets('search bar honors horizontal cutout insets', (tester) async {
      _setViewport(
        tester,
        const Size(844, 390),
        padding: const EdgeInsets.fromLTRB(44, 0, 44, 20),
      );
      await tester.pumpWidget(_app(_searchBar()));
      await tester.pump();
      expect(
        tester.getTopLeft(find.byType(BackButton)).dx,
        greaterThanOrEqualTo(44),
      );
      expect(
        tester.getTopRight(find.byType(TextField)).dx,
        lessThanOrEqualTo(800),
      );
    });

    testWidgets('app bars scale height for large text without overflow', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      for (final sliver in [false, true]) {
        await tester.pumpWidget(
          _app(
            _chrome(
              sliver: sliver,
              title: const Text(
                'A very long translated title that must ellipsize',
              ),
              actions: [
                IconButton(icon: const Icon(Icons.search), onPressed: () {}),
              ],
            ),
            textScale: 2.0,
          ),
        );
        await tester.pump();
        final height = sliver
            ? tester
                  .renderObject<RenderSliver>(find.byType(SliverAppbar))
                  .geometry!
                  .paintExtent
            : tester.getSize(find.byType(Appbar)).height;
        expect(
          height,
          sliver ? greaterThan(56) : closeTo(56, 0.01),
          reason: 'sliver=$sliver',
        );
        if (!sliver) {
          final bar = tester.getRect(find.byType(Appbar));
          final title = tester.getRect(
            find.text('A very long translated title that must ellipsize'),
          );
          expect(title.top, greaterThanOrEqualTo(bar.top));
          expect(title.bottom, lessThanOrEqualTo(bar.bottom));
        }
      }
    });

    testWidgets(
      'appbar in Scaffold.appBar reserves its painted height at large text',
      (tester) async {
        _setViewport(tester, const Size(360, 640));
        await tester.pumpWidget(
          _app(
            Scaffold(
              appBar: Appbar(title: const Text('Title')),
              body: const Text('Body content'),
            ),
            textScale: 2.0,
          ),
        );
        await tester.pump();
        final bar = tester.getRect(find.byType(Appbar));
        final body = tester.getRect(find.text('Body content'));
        expect(bar.height, closeTo(56, 0.01));
        expect(body.top, greaterThanOrEqualTo(bar.bottom));
      },
    );

    testWidgets('search bar scales height for large text without overflow', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(_app(_searchBar(), textScale: 2.0));
      await tester.pump();
      expect(
        tester
            .renderObject<RenderSliver>(find.byType(SliverSearchBar))
            .geometry!
            .paintExtent,
        greaterThan(56),
      );
    });

    testWidgets('search bar height helper matches rendered scaled bar', (
      tester,
    ) async {
      _setViewport(
        tester,
        const Size(844, 390),
        padding: const EdgeInsets.fromLTRB(44, 24, 44, 20),
      );
      late double helperHeight;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) {
              helperHeight = searchBarHeight(context);
              return _searchBar();
            },
          ),
          textScale: 2.0,
        ),
      );
      await tester.pump();
      final extent = tester
          .renderObject<RenderSliver>(find.byType(SliverSearchBar))
          .geometry!
          .paintExtent;
      expect(helperHeight, closeTo(extent, 0.01));
    });

    testWidgets('AppSearchBar honors horizontal cutout insets', (tester) async {
      _setViewport(
        tester,
        const Size(844, 390),
        padding: const EdgeInsets.fromLTRB(44, 0, 44, 20),
      );
      await tester.pumpWidget(_app(_appSearchBar()));
      await tester.pump();
      expect(
        tester.getTopLeft(find.byType(BackButton)).dx,
        greaterThanOrEqualTo(44),
      );
      expect(
        tester.getTopRight(find.byType(TextField)).dx,
        lessThanOrEqualTo(800),
      );
    });

    testWidgets('AppSearchBar scales height for large text', (tester) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(_app(_appSearchBar(), textScale: 2.0));
      await tester.pump();
      expect(tester.getSize(find.byType(AppSearchBar)).height, greaterThan(56));
    });

    testWidgets('hidden bottom nav label keeps an accessible name', (
      tester,
    ) async {
      _setViewport(tester, const Size(320, 568));
      await tester.pumpWidget(_app(_naviPane(tabCount: 7)));
      await tester.pump();
      // Top bar title plus the selected icon's accessible name when its
      // visual label is hidden on a narrow 7-tab bar.
      expect(
        find.bySemanticsLabel('VeryLongSection_0_VeryLongLocalizedLabel'),
        findsNWidgets(2),
      );
    });

    for (final entry in [
      (const Size(360, 640), 1.5, 5),
      (const Size(320, 568), 1.5, 5),
      (const Size(844, 390), 2.0, 5),
    ]) {
      testWidgets(
        'navi pane chrome fits ${entry.$1} @ ${entry.$2}x with ${entry.$3} tabs',
        (tester) async {
          _setViewport(tester, entry.$1);
          await tester.pumpWidget(
            _app(_naviPane(tabCount: entry.$3), textScale: entry.$2),
          );
          await tester.pump();
          for (var i = 0; i < entry.$3; i++) {
            final g0 = dockedPillGeometry(
              barWidth: entry.$1.width,
              tabCount: entry.$3,
              selectedIndex: i.toDouble(),
              stretch: 0,
            );
            expect(g0.left, greaterThanOrEqualTo(0));
            expect(g0.left + g0.width, lessThanOrEqualTo(entry.$1.width));
          }
          final wide = entry.$1.width > changePoint;
          if (wide) {
            await tester.pumpAndSettle();
            expect(find.byKey(const Key('docked_pill')), findsNothing);
          } else {
            final pill = tester.getRect(find.byKey(const Key('docked_pill')));
            expect(pill.left, greaterThanOrEqualTo(0));
            expect(pill.right, lessThanOrEqualTo(entry.$1.width));
            expect(pill.width, greaterThan(0));
          }
        },
      );
    }
  });
}
