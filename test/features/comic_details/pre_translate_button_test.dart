import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_details/comic_page_widgets.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/features/reader/pre_translation_tasks.dart';
import 'package:venera_unified/foundation/comic_type.dart';

class _TestSource extends Fake implements ComicSource {
  @override
  final String key = 'test_pretranslate_source';

  @override
  final CommentsLoader? commentsLoader = null;
}

void main() {
  testWidgets(
    'ComicActionsBar keeps idle Pre-translate button compact and tracks live progress',
    (tester) async {
      final manager = PreTranslationTaskManager.instance;
      final savedCurrent = List<PreTranslationTask>.of(manager.currentTasks);
      addTearDown(() {
        manager.currentTasks
          ..clear()
          ..addAll(savedCurrent);
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        manager.notifyListeners();
      });

      final source = _TestSource();
      final comic = ComicDetails.fromJson({
        'comicId': 'comic-1',
        'title': 'Sample Comic',
        'cover': '',
        'tags': <String, List<String>>{},
        'sourceKey': source.key,
      });
      var tapped = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: FavoritesScope(
            manager: LocalFavoritesManager(),
            child: Scaffold(
              body: CustomScrollView(
                slivers: [
                  ComicActionsBar(
                    comic: comic,
                    comicSource: source,
                    history: null,
                    dataIsLiked: null,
                    likesCount: null,
                    isLiked: false,
                    isLiking: false,
                    isFavorite: false,
                    isAddToLocalFav: false,
                    readLaterAction: const SizedBox.shrink(),
                    likeOrUnlike: () {},
                    openFavPanel: () {},
                    quickFavorite: () {},
                    showComments: () {},
                    share: () {},
                    download: () {},
                    continueRead: () {},
                    read: () {},
                    onPreTranslate: () => tapped++,
                    onTranslationMenu: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final stackFinder = find.byType(IndexedStack);
      expect(stackFinder, findsOneWidget);
      expect(tester.widget<IndexedStack>(stackFinder).index, 0);
      expect(find.text('Pre-translate'), findsOneWidget);

      await tester.tap(find.text('Pre-translate'));
      expect(tapped, 1);

      final chapter = PreTranslationChapter(
        eid: '1',
        title: 'Ch 1',
        total: 10,
        done: 5,
      );
      manager.currentTasks.insert(
        0,
        PreTranslationTask(
          id: 'task-1',
          cid: comic.id,
          sourceKey: comic.sourceKey,
          comicType: ComicType.fromKey(comic.sourceKey),
          title: comic.title,
          chapters: [chapter],
          createdAt: DateTime(2026, 12, 30),
        ),
      );
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      manager.notifyListeners();
      await tester.pump();

      expect(tester.widget<IndexedStack>(stackFinder).index, 1);
      expect(find.text('Translating 50%'), findsOneWidget);
    },
  );
}
