import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/progress_bar.dart';
import 'package:venera_unified/features/reader/scaffold.dart';

void main() {
  test('compact landscape thresholds match upstream', () {
    expect(ReaderScaffoldState.useCompactLayout(const Size(667, 375)), isTrue);
    expect(ReaderScaffoldState.useCompactLayout(const Size(600, 520)), isTrue);
    expect(
      ReaderScaffoldState.useCompactLayout(const Size(1024, 768)),
      isFalse,
    );
    expect(ReaderScaffoldState.useCompactLayout(const Size(520, 600)), isFalse);
    expect(ReaderScaffoldState.useCompactLayout(const Size(800, 601)), isFalse);
    expect(ReaderScaffoldState.useCompactLayout(const Size(519, 400)), isFalse);
    expect(ReaderScaffoldState.useCompactLayout(const Size(375, 667)), isFalse);
  });

  Widget bar({required bool compact}) => MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: ReaderBottomBar(
          compact: compact,
          label: 'P1',
          actions: const [],
          page: 1,
          maxPage: 10,
          reversed: false,
          isOpen: true,
          onPageChanged: (_) {},
          onPrevious: () {},
          onNext: () {},
        ),
      ),
    ),
  );

  testWidgets('bottom bar drops the spacer in compact mode', (tester) async {
    await tester.pumpWidget(bar(compact: false));
    final normal = tester.getSize(find.byType(ReaderBottomBar)).height;
    await tester.pumpWidget(bar(compact: true));
    final compact = tester.getSize(find.byType(ReaderBottomBar)).height;
    // The open bar paints a 0.5px top border on top of its content height.
    expect(normal, closeTo(ReaderBottomBar.height, 1.0));
    expect(compact, closeTo(ReaderBottomBar.compactHeight, 1.0));
    expect(
      normal - compact,
      ReaderBottomBar.height - ReaderBottomBar.compactHeight,
    );
  });
}
