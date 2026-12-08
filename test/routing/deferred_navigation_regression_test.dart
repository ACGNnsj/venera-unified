import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/source.dart';
import 'package:venera_unified/routing/app_links.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/routing/handle_text_share.dart';

import '../support/comic_source_fixture.dart';

void main() {
  final sources = <ComicSource>[];
  setUp(() {
    configureComicSourceRegistry(
      all: () => sources,
      find: (key) => sources.where((s) => s.key == key).firstOrNull,
      fromIntKey: (_) => null,
      isEmpty: () => sources.isEmpty,
    );
  });
  tearDown(() {
    sources.clear();
    appNavigation.clearPendingNavigation();
    appNavigation.mainNavigatorKey = null;
  });

  Future<void> pumpApp(WidgetTester tester) async {
    final main = GlobalKey<NavigatorState>();
    appNavigation.mainNavigatorKey = main;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: appNavigation.rootNavigatorKey,
        home: Navigator(
          key: main,
          onGenerateRoute: (_) =>
              MaterialPageRoute(builder: (_) => const Text('Home')),
        ),
      ),
    );
  }

  testWidgets(
    'a shared text waits for the app lock before it opens the search page',
    (tester) async {
      await pumpApp(tester);
      final release = appNavigation.acquireAuthLock();

      expect(
        handleTextShare(
          'keyword',
          searchPageBuilder: (keyword) => Text('Search:$keyword'),
        ),
        isTrue,
      );
      await tester.pump();
      expect(find.text('Search:keyword'), findsNothing);

      release();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Search:keyword'), findsOneWidget);
    },
  );

  testWidgets(
    'a deep link waits for the app lock before it opens the linked page',
    (tester) async {
      await pumpApp(tester);
      sources.add(
        _LinkSource('source', LinkHandler(['match.test'], (_) => '42')),
      );
      final release = appNavigation.acquireAuthLock();

      expect(
        await handleAppLink(
          Uri.parse('https://match.test/42'),
          comicPageBuilder: (_, _) => const Text('Linked Comic'),
        ),
        isTrue,
      );
      await tester.pump();
      expect(find.text('Linked Comic'), findsNothing);

      release();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Linked Comic'), findsOneWidget);
    },
  );

  testWidgets(
    'a deferred navigation is dropped when its owner is no longer active',
    (tester) async {
      await pumpApp(tester);
      final release = appNavigation.acquireAuthLock();
      var active = true;
      var ran = false;
      appNavigation.deferUntilReady(() {
        ran = true;
      }, isActive: () => active);

      active = false;
      release();
      await tester.pump();
      expect(ran, isFalse);
    },
  );
}

class _LinkSource extends ComicSourceFixture {
  _LinkSource(String key, this._handler) : super(key: key);
  final LinkHandler _handler;
  @override
  LinkHandler get linkHandler => _handler;
}
