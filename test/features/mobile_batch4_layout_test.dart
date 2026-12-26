import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/features/comic_details/comments_preview.dart';
import 'package:venera_unified/features/comic_source/models.dart';
import 'package:venera_unified/features/comic_widgets/comic_list.dart';
import 'package:venera_unified/features/comic_widgets/comic_tile.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/features/history/image_favorites.dart';
import 'package:venera_unified/features/history/image_favorites_models.dart';
import 'package:venera_unified/features/image_favorites/image_favorites_summary.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/foundation/translations.dart';

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => tester.view.physicalSize = const Size(800, 600));
}

Widget _app(Widget home, {double textScale = 1}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(
      context,
    ).copyWith(textScaler: TextScaler.linear(textScale)),
    child: child!,
  ),
  home: home,
);

class _StubImageFavoritesManager extends ImageFavoriteManager {
  _StubImageFavoritesManager() : super.create(history: HistoryManager.create());

  @override
  Future<ImageFavoritesComputed> compute() async => ImageFavoritesComputed(
    [
      const TextWithCount('VeryLongImageFavoriteTag', 1234),
      const TextWithCount('AnotherTag', 999),
    ],
    const [],
    const [],
    1234,
  );
}

void main() {
  setUpAll(() {
    App.dataPath = Directory.systemTemp.path;
    App.cachePath = Directory.systemTemp.path;
  });

  group('Batch 4 secondary pages mobile layout', () {
    testWidgets('comment preview card fits 320dp and scales with text', (
      tester,
    ) async {
      _setViewport(tester, const Size(320, 568));
      const body = 'Long comment body for narrow viewport';
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: CustomScrollView(
              slivers: [
                ComicCommentsPreview(
                  comments: [
                    Comment.fromJson({
                      'userName': 'Commenter',
                      'content': body,
                      'time': '2026-12-26',
                    }),
                  ],
                  showMore: () {},
                ),
              ],
            ),
          ),
          textScale: 2.0,
        ),
      );
      await tester.pump();
      expect(tester.getRect(find.text(body)).right, lessThanOrEqualTo(320));
      expect(tester.getRect(find.byType(ListView)).height, greaterThan(184));
      expect(tester.takeException(), isNull);
    });

    testWidgets('comic list page selector grows past 84dp at 2.0x text', (
      tester,
    ) async {
      _setViewport(tester, const Size(320, 568));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: ComicList(
              initialPage: 2,
              loadPage: (page) async => Res(const <Comic>[], subData: 3),
            ),
          ),
          textScale: 2.0,
        ),
      );
      await tester.pumpAndSettle();
      final backRect = tester.getRect(
        find.ancestor(
          of: find.text('Back'.tl),
          matching: find.byType(FilledButton),
        ),
      );
      expect(backRect.width, greaterThan(84));
      expect(find.byType(FittedBox), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('detailed comic tile tag capsule scales with text', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SizedBox(
              height: 140,
              child: ComicTile(
                comic: const Comic(
                  'Tag Test Comic',
                  '',
                  'id',
                  null,
                  ['group:longTagName'],
                  '',
                  'source',
                  null,
                  null,
                ),
                displayMode: ComicTileDisplayMode.detailed,
              ),
            ),
          ),
          textScale: 1.5,
        ),
      );
      await tester.pump();
      final capsule = find
          .ancestor(
            of: find.text('longTagName'),
            matching: find.byType(Container),
          )
          .first;
      expect(tester.getRect(capsule).height, greaterThanOrEqualTo(28));
      expect(tester.takeException(), isNull);
    });

    testWidgets('image favorites chart line fits 1.5x text and 4-digit count', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: CustomScrollView(
              slivers: [
                ImageFavoritesSummary(manager: _StubImageFavoritesManager()),
              ],
            ),
          ),
          textScale: 1.5,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('1234').last, findsOneWidget);
      final labelTapTarget = find
          .ancestor(
            of: find.text('VeryLongImageFavoriteTag'),
            matching: find.byType(ClickInkWell),
          )
          .first;
      expect(tester.getRect(labelTapTarget).height, greaterThanOrEqualTo(28));
      expect(
        tester.getRect(find.text('1234').last).height,
        lessThanOrEqualTo(30),
      );
      final countColumn = find
          .ancestor(of: find.text('1234').last, matching: find.byType(SizedBox))
          .first;
      final otherCountColumn = find
          .ancestor(of: find.text('999'), matching: find.byType(SizedBox))
          .first;
      expect(
        tester.getRect(countColumn).width,
        closeTo(tester.getRect(otherCountColumn).width, 1.0),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('image favorites chart label tap target fills 28dp at 1.0x', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: CustomScrollView(
              slivers: [
                ImageFavoritesSummary(manager: _StubImageFavoritesManager()),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final labelTapTarget = find
          .ancestor(
            of: find.text('VeryLongImageFavoriteTag'),
            matching: find.byType(ClickInkWell),
          )
          .first;
      expect(tester.getRect(labelTapTarget).height, greaterThanOrEqualTo(28));
      expect(tester.takeException(), isNull);
    });

    testWidgets('AppTabBar grows with text and keeps indicator in bounds', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: DefaultTabController(
              length: 2,
              child: AppTabBar(
                tabs: [
                  Tab(text: 'VeryLongTabLabel'.tl),
                  Tab(text: 'AnotherLongTabLabel'.tl),
                ],
              ),
            ),
          ),
          textScale: 2.0,
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(AppTabBar)).height, greaterThan(48));
      expect(tester.takeException(), isNull);
    });

    testWidgets('detailed comic tile tag capsule does not clip at 3.2x text', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SizedBox(
              height: 220,
              child: ComicTile(
                comic: const Comic(
                  'Tag Test Comic',
                  '',
                  'id',
                  null,
                  ['group:longTagName'],
                  '',
                  'source',
                  null,
                  null,
                ),
                displayMode: ComicTileDisplayMode.detailed,
              ),
            ),
          ),
          textScale: 3.2,
        ),
      );
      await tester.pump();
      final capsule = find
          .ancestor(
            of: find.text('longTagName'),
            matching: find.byType(Container),
          )
          .first;
      expect(tester.getRect(capsule).height, greaterThanOrEqualTo(51));
      expect(tester.takeException(), isNull);
    });

    testWidgets('detailed comic tile tag capsule does not clip at 4.0x text', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: SizedBox(
              height: 260,
              child: ComicTile(
                comic: const Comic(
                  'Tag Test Comic',
                  '',
                  'id',
                  null,
                  ['group:longTagName'],
                  '',
                  'source',
                  null,
                  null,
                ),
                displayMode: ComicTileDisplayMode.detailed,
              ),
            ),
          ),
          textScale: 4.0,
        ),
      );
      await tester.pump();
      final capsule = find
          .ancestor(
            of: find.text('longTagName'),
            matching: find.byType(Container),
          )
          .first;
      expect(tester.getRect(capsule).height, greaterThanOrEqualTo(70));
      expect(tester.takeException(), isNull);
    });

    testWidgets('image favorites header grows past 56dp at 3.2x text', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: CustomScrollView(
              slivers: [
                ImageFavoritesSummary(manager: _StubImageFavoritesManager()),
              ],
            ),
          ),
          textScale: 3.2,
        ),
      );
      await tester.pumpAndSettle();
      final header = find
          .ancestor(
            of: find.text('Image Favorites'.tl),
            matching: find.byType(Row),
          )
          .first;
      expect(tester.getRect(header).height, greaterThanOrEqualTo(70));
      expect(tester.takeException(), isNull);
    });

    testWidgets('comment preview keeps body space at 3.2x text', (
      tester,
    ) async {
      _setViewport(tester, const Size(320, 568));
      const body = 'Long comment body for narrow viewport';
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: CustomScrollView(
              slivers: [
                ComicCommentsPreview(
                  comments: [
                    Comment.fromJson({
                      'userName': 'Commenter',
                      'content': body,
                      'time': '2026-12-26 12:34',
                    }),
                  ],
                  showMore: () {},
                ),
              ],
            ),
          ),
          textScale: 3.2,
        ),
      );
      await tester.pump();
      expect(
        tester.getRect(find.byType(ListView)).height,
        greaterThanOrEqualTo(260),
      );
      expect(tester.takeException(), isNull);
    });
  });
}
