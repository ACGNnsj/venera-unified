import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_source/source.dart';
import 'package:venera_unified/features/reader/exit_guard.dart';
import 'package:venera_unified/foundation/application_update_completion.dart';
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
    appNavigation.mainNavigatorKey = null;
  });

  testWidgets('a deep link waits for the visible reader to finish saving', (
    tester,
  ) async {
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

    final handled = handleAppLink(
      Uri.parse('https://match.test/42'),
      comicPageBuilder: (_, _) => const Text('Linked Comic'),
    );
    await tester.pump();
    expect(preparations, 1);
    expect(find.text('Linked Comic'), findsNothing);
    expect(find.text('Reader'), findsOneWidget);
    saving.complete(() {});
    await tester.pumpAndSettle();

    expect(await handled, isTrue);
    expect(find.text('Reader'), findsNothing);
    expect(find.text('Linked Comic'), findsOneWidget);
  });

  testWidgets('a deep link closes pages stacked over the reader first', (
    tester,
  ) async {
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
    appNavigation.rootContext.to(
      () => const Scaffold(body: Text('Reader Overlay')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reader Overlay'), findsOneWidget);

    final handled = handleAppLink(
      Uri.parse('https://match.test/42'),
      comicPageBuilder: (_, _) => const Text('Linked Comic'),
    );
    for (var i = 0; i < 10 && preparations == 0; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(preparations, 1);
    expect(find.text('Linked Comic'), findsNothing);
    saving.complete(() {});
    await tester.pumpAndSettle();

    expect(await handled, isTrue);
    expect(find.text('Reader Overlay'), findsNothing);
    expect(find.text('Reader'), findsNothing);
    expect(find.text('Linked Comic'), findsOneWidget);
  });

  testWidgets(
    'an incoming comic link retires an upgrade notice without invoking explicit dismissal',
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
      var acknowledged = false;
      final notice = RawDialogRoute<bool>(
        settings: const RouteSettings(
          name: applicationUpdateCompletionRouteName,
        ),
        barrierDismissible: false,
        pageBuilder: (_, _, _) => PopScope<bool>(
          canPop: false,
          onPopInvokedWithResult: (_, _) => acknowledged = true,
          child: const Dialog(child: Text('Upgrade notice')),
        ),
      );
      final noticeResult = appNavigation.rootNavigatorKey.currentState!.push(
        notice,
      );
      await tester.pumpAndSettle();
      expect(find.text('Upgrade notice'), findsOneWidget);
      final handled = handleAppLink(
        Uri.parse('https://match.test/42'),
        comicPageBuilder: (_, _) => const Text('Linked Comic'),
      );
      await tester.pumpAndSettle();
      expect(await handled, isTrue);
      expect(await noticeResult, isFalse);
      expect(acknowledged, isFalse);
      expect(find.text('Linked Comic'), findsOneWidget);
      expect(find.text('Upgrade notice'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}

class _LinkSource extends ComicSourceFixture {
  _LinkSource(String key, this._handler) : super(key: key);
  final LinkHandler _handler;
  @override
  LinkHandler get linkHandler => _handler;
}
