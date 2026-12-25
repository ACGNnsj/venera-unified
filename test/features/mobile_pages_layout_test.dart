import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/features/comic_details/comic_page_widgets.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/features/favorites/local_favorites_page.dart';
import 'package:venera_unified/features/search/search_page.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/global_state.dart';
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

ComicSource _source() => ComicSource(
  'Target source',
  'target',
  null,
  null,
  null,
  null,
  const [],
  SearchPageData(
    null,
    (keyword, page, options) async => Res(const <Comic>[]),
    null,
  ),
  null,
  null,
  null,
  null,
  null,
  null,
  'target.js',
  '',
  '1.0.0',
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  false,
  false,
  null,
  null,
);

void main() {
  setUpAll(() {
    App.dataPath = Directory.systemTemp.path;
    App.cachePath = Directory.systemTemp.path;
  });

  group('mobile pages layout regressions', () {
    testWidgets('settings header and button fit 360dp at 2.0x text', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: CustomScrollView(
              slivers: [
                SettingPartTitle(
                  title: 'A very long localized settings group title',
                  icon: Icons.settings,
                ),
                SliverToBoxAdapter(
                  child: CallbackSetting(
                    title: 'Very long setting title for narrow phones',
                    actionTitle: 'A very long action button label',
                    callback: () {},
                  ),
                ),
              ],
            ),
          ),
          textScale: 2.0,
        ),
      );
      await tester.pump();
      final button = tester.getRect(find.byType(Button).first);
      expect(button.height, greaterThanOrEqualTo(36));
      expect(tester.takeException(), isNull);
    });

    testWidgets('comic detail action bar grows past 48dp at 2.0x text', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      await tester.pumpWidget(
        _app(
          FavoritesScope(
            manager: LocalFavoritesManager.independent(),
            child: Scaffold(
              body: CustomScrollView(
                slivers: [
                  ComicActionsBar(
                    comic: ComicDetails.fromJson({
                      'title': 'Comic',
                      'cover': 'cover',
                    }),
                    comicSource: _source(),
                    history: null,
                    dataIsLiked: null,
                    likesCount: 12,
                    isLiked: false,
                    isLiking: false,
                    isFavorite: false,
                    isAddToLocalFav: false,
                    readLaterAction: const SizedBox(),
                    likeOrUnlike: () {},
                    openFavPanel: () {},
                    quickFavorite: () {},
                    showComments: () {},
                    share: () {},
                    download: () {},
                    continueRead: () {},
                    read: () {},
                  ),
                ],
              ),
            ),
          ),
          textScale: 2.0,
        ),
      );
      await tester.pump();
      final bar = tester.getRect(find.byType(SingleChildScrollView));
      expect(bar.height, greaterThan(48));
      expect(tester.takeException(), isNull);
    });

    testWidgets('local favorites compact top bar moves filter into menu', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      final manager = LocalFavoritesManager.independent();
      await tester.runAsync(() => manager.init());
      addTearDown(() => manager.closeAndWait());
      await tester.pumpWidget(
        _app(
          FavoritesScope(
            manager: manager,
            child: Scaffold(
              body: LocalFavoritesPage(
                folder: 'My Folder',
                showFolders: () {},
                onFolderSelected: (_, _) {},
                updateFolderList: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.sort_rounded), findsNothing);
      await tester.tap(find.byType(MenuButton));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.sort_rounded), findsOneWidget);
      final path = tester.getRect(
        find.byKey(const ValueKey('favorite-path-current')),
      );
      expect(path.width, greaterThanOrEqualTo(90));
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'search suggestion row ellipsizes long translation in landscape',
      (tester) async {
        _setViewport(tester, const Size(844, 390));
        await tester.pumpWidget(
          _app(
            Scaffold(
              body: SearchSuggestionTile(
                value: Pair('超长中文标签名称', TranslationType.other),
                subTitle: '这是一个非常非常长的译名用来验证横屏下的省略与不溢出',
                showMethod: false,
                showTranslation: true,
                onSelected: (_, _) {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.getSize(find.text('超长中文标签名称')).width, greaterThan(0));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('compact local favorites toolbar keeps active filter badge', (
      tester,
    ) async {
      _setViewport(tester, const Size(360, 640));
      final manager = LocalFavoritesManager.independent();
      await tester.runAsync(() => manager.init());
      addTearDown(() => manager.closeAndWait());
      appdata.implicitData['local_favorites_read_filter'] = 'Completed';
      addTearDown(
        () => appdata.implicitData.remove('local_favorites_read_filter'),
      );
      await tester.pumpWidget(
        _app(
          FavoritesScope(
            manager: manager,
            child: Scaffold(
              body: LocalFavoritesPage(
                folder: 'My Folder',
                showFolders: () {},
                onFolderSelected: (_, _) {},
                updateFolderList: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Badge), findsOneWidget);
      expect(find.bySemanticsLabel('Filter active'.tl), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'search suggestion title uses space left by short translation',
      (tester) async {
        _setViewport(tester, const Size(844, 390));
        const title = '超长中文标签名称超长中文标签名称超长中文标签名称超长中文标签名称';
        await tester.pumpWidget(
          _app(
            Scaffold(
              body: SearchSuggestionTile(
                value: Pair(title, TranslationType.other),
                subTitle: '短译名',
                showMethod: false,
                showTranslation: true,
                onSelected: (_, _) {},
              ),
            ),
          ),
        );
        await tester.pump();
        expect(tester.getRect(find.text(title)).width, greaterThan(500));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
