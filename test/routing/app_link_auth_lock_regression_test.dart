import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/source.dart';
import 'package:venera_unified/features/reader/exit_guard.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/routing/app_links.dart';
import 'package:venera_unified/routing/app_navigation.dart';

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

  testWidgets(
    'a deep link keeps the reader mounted while the app lock is active',
    (tester) async {
      final main = GlobalKey<NavigatorState>();
      appNavigation.mainNavigatorKey = main;
      sources.add(
        _LinkSource('source', LinkHandler(['match.test'], (_) => '42')),
      );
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
      final saving = Completer<void Function()>();
      var preparations = 0;
      appNavigation.rootContext.to(
        () => ReaderExitGuard(
          prepare: () {
            preparations++;
            return saving.future;
          },
          holdForLeave: () => () {},
          onError: (error, _) => fail('Unexpected save error: $error'),
          child: const Scaffold(body: Text('Reader')),
        ),
      );
      await tester.pumpAndSettle();

      final release = appNavigation.acquireAuthLock();
      expect(appNavigation.isAuthActive, isTrue);
      expect(appNavigation.isReadyForNavigation, isFalse);

      final handled = handleAppLink(
        Uri.parse('https://match.test/42'),
        comicPageBuilder: (_, _) => const Text('Linked Comic'),
      );
      expect(await handled, isTrue);
      await tester.pump();
      expect(preparations, 0);
      expect(find.text('Reader'), findsOneWidget);
      expect(find.text('Linked Comic'), findsNothing);

      appNavigation.clearPendingNavigation();
      release();
      expect(appNavigation.isAuthActive, isFalse);
      expect(appNavigation.isReadyForNavigation, isTrue);
    },
  );
}

class _LinkSource extends ComicSourceFixture {
  _LinkSource(String key, this._handler) : super(key: key);
  final LinkHandler _handler;
  @override
  LinkHandler get linkHandler => _handler;
}
