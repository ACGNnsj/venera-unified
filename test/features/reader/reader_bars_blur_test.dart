import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/progress_bar.dart';
import 'package:venera_unified/features/reader/top_bar.dart';

void main() {
  testWidgets('ReaderTopBar disables BackdropFilter when blur is 0', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderTopBar(
            title: 'Demo',
            actions: const [],
            onBack: () {},
            blur: 0,
          ),
        ),
      ),
    );
    final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
    expect(filter.enabled, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderTopBar(
            title: 'Demo',
            actions: const [],
            onBack: () {},
            blur: 15,
          ),
        ),
      ),
    );
    final activeFilter = tester.widget<BackdropFilter>(
      find.byType(BackdropFilter),
    );
    expect(activeFilter.enabled, isTrue);
  });

  testWidgets('ReaderBottomBar disables BackdropFilter when blur is 0', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderBottomBar(
            label: 'P1',
            actions: const [],
            page: 1,
            maxPage: 10,
            reversed: false,
            isOpen: false,
            blur: 0,
            onPageChanged: (_) {},
            onPrevious: () {},
            onNext: () {},
          ),
        ),
      ),
    );
    final filter = tester.widget<BackdropFilter>(find.byType(BackdropFilter));
    expect(filter.enabled, isFalse);
  });
}
