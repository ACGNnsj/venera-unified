import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/progress_bar.dart';
import 'package:venera_unified/features/reader/reader_controller.dart';
import 'package:venera_unified/features/reader/waterfall_controller.dart';
import 'package:venera_unified/features/reader/waterfall_flow.dart';

void main() {
  test(
    'an empty chapter reports a retryable failure that a retry clears',
    () async {
      final controller = ReaderController(
        pageCount: () => 1,
        chapterCount: () => 1,
        animationEnabled: () => false,
        viewport: () => null,
        onChanged: () {},
        onPageChanged: () {},
        onError: (error, stack) {},
      );
      addTearDown(controller.dispose);

      final failed = await controller.loadContent(
        controller.beginContentLoad(),
        beforeLoad: () async {},
        loadImages: (_) async => const <String>[],
        prepareMode: () async {},
      );
      expect(failed, ReaderContentLoadResult.failed);
      expect(controller.content.error, emptyReaderChapter.message);

      final ready = await controller.loadContent(
        controller.beginContentLoad(),
        beforeLoad: () async {},
        loadImages: (_) async => const ['file://image'],
        prepareMode: () async {},
      );
      expect(ready, ReaderContentLoadResult.ready);
      expect(controller.content.error, isNull);
      expect(controller.content.images, ['file://image']);
    },
  );

  test(
    'navigating to an empty chapter keeps the current chapter visible',
    () async {
      var recovered = false;
      final controller =
          WaterfallController(
            maxChapter: 8,
            load: (chapter, scope) async {
              if (chapter == 4 && !recovered) return const <String>[];
              return ['$chapter-a'];
            },
            chapterId: (chapter) => 'chapter-$chapter',
            onChanged: () {},
            onPreviousError: (error, stack) {},
          )..initialize(
            WaterfallChapterSegment(
              chapter: 3,
              eid: 'chapter-3',
              images: const ['3-a', '3-b'],
            ),
          );
      addTearDown(controller.dispose);

      await expectLater(
        controller.navigate(4),
        throwsA(same(emptyReaderChapter)),
      );
      expect(controller.flow.segmentOfChapter(4), isNull);
      expect(controller.flow.firstChapter, 3);
      expect(controller.flow.imageRefAt(1)!.imageKey, '3-a');

      recovered = true;
      expect(await controller.navigate(4), isTrue);
      expect(controller.flow.firstChapter, 4);
      expect(controller.flow.imageRefAt(1)!.imageKey, '4-a');
    },
  );

  testWidgets('the bottom bar hides page controls without images', (
    tester,
  ) async {
    Future<void> pumpBar(int maxPage) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderBottomBar(
            label: null,
            actions: const [],
            page: 1,
            maxPage: maxPage,
            reversed: false,
            isOpen: true,
            onPageChanged: (_) {},
            onPrevious: () {},
            onNext: () {},
          ),
        ),
      ),
    );

    await pumpBar(0);
    expect(find.byType(ReaderProgressSlider), findsNothing);

    await pumpBar(1);
    expect(find.byType(ReaderProgressSlider), findsOneWidget);
  });
}
