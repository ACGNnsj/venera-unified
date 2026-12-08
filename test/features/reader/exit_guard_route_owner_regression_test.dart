import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/exit_guard.dart';

void main() {
  testWidgets('a route owner lets routing request the reader exit', (
    tester,
  ) async {
    final navigator = GlobalKey<NavigatorState>();
    final saving = Completer<void Function()>();
    var preparations = 0;
    late Route<dynamic> readerRoute;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: const Scaffold(body: Text('Home')),
      ),
    );
    unawaited(
      navigator.currentState!.push<void>(
        MaterialPageRoute(
          builder: (context) {
            readerRoute = ModalRoute.of(context)!;
            return ReaderExitGuard(
              prepare: () {
                preparations++;
                return saving.future;
              },
              holdForLeave: () => () {},
              onError: (error, stack) => fail('Unexpected save error: $error'),
              child: const Scaffold(body: Text('Reader')),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(ReaderExitGuard.hasActiveReader(navigator.currentState!), isTrue);
    final exit = ReaderExitGuard.requestRouteExit(readerRoute);
    expect(exit, isNotNull);
    await tester.pump();
    expect(preparations, 1);
    expect(find.text('Reader'), findsOneWidget);

    saving.complete(() {});
    await exit;
    await tester.pumpAndSettle();
    expect(find.text('Reader'), findsNothing);
    expect(ReaderExitGuard.hasActiveReader(navigator.currentState!), isFalse);
  });

  testWidgets('a route without a reader has no exit owner', (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    late Route<dynamic> homeRoute;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Builder(
          builder: (context) {
            homeRoute = ModalRoute.of(context)!;
            return const Scaffold(body: Text('Home'));
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(ReaderExitGuard.requestRouteExit(homeRoute), isNull);
    expect(ReaderExitGuard.hasActiveReader(navigator.currentState!), isFalse);
  });
}
