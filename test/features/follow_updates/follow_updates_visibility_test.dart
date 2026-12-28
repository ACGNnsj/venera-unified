import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart';
import 'package:venera_unified/features/comic_widgets/keyword_hidden_notice.dart';
import 'package:venera_unified/features/favorites/favorites.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/features/follow_updates/follow_updates.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';

class _FakeFavorites extends Fake implements LocalFavoritesManager {
  _FakeFavorites(this.comics);

  List<FavoriteItemWithUpdateInfo> comics;
  final markedReadBatches = <List<FavoriteItem>>[];

  @override
  int get connectionGeneration => 1;

  @override
  List<String> get folderNames => ['following'];

  @override
  bool existsFolder(String name) => name == 'following';

  @override
  List<FavoriteItemWithUpdateInfo> getComicsWithUpdatesInfo(String folder) =>
      comics;

  @override
  Future<void> markAllAsRead(String folder, List<FavoriteItem> items) async {
    markedReadBatches.add(List<FavoriteItem>.from(items));
    final readIds = items.map((item) => item.id).toSet();
    comics = [
      for (final comic in comics)
        if (readIds.contains(comic.id))
          FavoriteItemWithUpdateInfo(
            comic,
            comic.updateTime,
            false,
            comic.lastCheckTime?.millisecondsSinceEpoch,
          )
        else
          comic,
    ];
  }
}

FavoriteItemWithUpdateInfo _comic(
  String id,
  String title, {
  bool hasNewUpdate = true,
  List<String> tags = const [],
  String? updateTime = '2026-12-28',
}) => FavoriteItemWithUpdateInfo(
  FavoriteItem(
    id: id,
    name: title,
    coverPath: '',
    author: 'Author',
    type: ComicType.local,
    tags: tags,
  ),
  updateTime,
  hasNewUpdate,
  null,
);

FollowUpdatesRuntime _runtime() => FollowUpdatesRuntime(
  folder: () => null,
  isChecking: () => false,
  waitForDownload: () async {},
  createTask: (_) => throw StateError('Unexpected task'),
  onError: (_, _) {},
  observeChanges: (_) => () {},
);

void main() {
  late dynamic previousFolder;
  late dynamic previousFilterPersonal;
  late dynamic previousBlockedWords;
  late dynamic previousKeywordRules;
  late dynamic previousMaskStrength;

  setUp(() {
    App.dataPath = Directory.systemTemp.path;
    previousFolder = appdata.settings['followUpdatesFolder'];
    previousFilterPersonal = appdata.settings['filterPersonalComicLists'];
    previousBlockedWords = appdata.settings['blockedWords'];
    previousKeywordRules = appdata.settings['blockedComicKeywordRules'];
    previousMaskStrength = appdata.settings['contentMaskStrength'];
    appdata.settings['followUpdatesFolder'] = 'following';
    appdata.settings['filterPersonalComicLists'] = true;
    appdata.settings['blockedWords'] = <String>['spoiler'];
    appdata.settings['blockedComicKeywordRules'] = <String, dynamic>{};
    appdata.settings['contentMaskStrength'] = 'off';
  });

  tearDown(() {
    appdata.settings['followUpdatesFolder'] = previousFolder;
    appdata.settings['filterPersonalComicLists'] = previousFilterPersonal;
    appdata.settings['blockedWords'] = previousBlockedWords;
    appdata.settings['blockedComicKeywordRules'] = previousKeywordRules;
    appdata.settings['contentMaskStrength'] = previousMaskStrength;
  });

  test(
    'debugIsFollowUpdateItemVisible respects personal keyword hide vs blur',
    () {
      final visible = _comic('1', 'Safe Comic');
      final hidden = _comic('2', 'Contains spoiler text');
      expect(debugIsFollowUpdateItemVisible(visible), isTrue);
      expect(debugIsFollowUpdateItemVisible(hidden), isFalse);

      // Blur rules keep the comic visible in update counts and notifications.
      appdata.settings['blockedComicKeywordRules'] = {
        'spoiler': {'action': KeywordRuleAction.blur.name},
      };
      expect(debugIsFollowUpdateItemVisible(hidden), isTrue);

      // Source-qualified exactId rules match `${sourceKey}@${id}`.
      appdata.settings['blockedWords'] = <String>['exactId:local@1'];
      appdata.settings['blockedComicKeywordRules'] = <String, dynamic>{};
      expect(debugIsFollowUpdateItemVisible(visible), isFalse);
      expect(debugIsFollowUpdateItemVisible(hidden), isTrue);
    },
  );

  testWidgets(
    'FollowUpdatesWidget counts only visible updates and refreshes on settings change',
    (tester) async {
      final favorites = _FakeFavorites([
        _comic('1', 'Visible Update'),
        _comic('2', 'Hidden spoiler Update'),
      ]);
      final runtime = _runtime();
      addTearDown(runtime.dispose);

      await tester.pumpWidget(
        FollowUpdatesScope(
          runtime: runtime,
          child: FavoritesScope(
            manager: favorites,
            child: const MaterialApp(
              home: Scaffold(
                body: CustomScrollView(slivers: [FollowUpdatesWidget()]),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('1 updates'), findsOneWidget);
      expect(
        tester
            .widgetList<SimpleComicTile>(find.byType(SimpleComicTile))
            .map((tile) => tile.comic.id),
        ['1'],
      );

      // Disabling personal list filtering immediately restores the hidden update.
      appdata.settings['filterPersonalComicLists'] = false;
      appdata.settings.notifyListeners();
      await tester.pump();

      expect(find.text('2 updates'), findsOneWidget);
      expect(
        tester
            .widgetList<SimpleComicTile>(find.byType(SimpleComicTile))
            .map((tile) => tile.comic.id),
        ['1', '2'],
      );
    },
  );

  testWidgets(
    'FollowUpdatesPage marks only visible updates as read and keeps hidden updates',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final favorites = _FakeFavorites([
        _comic('1', 'Visible Update'),
        _comic('2', 'Hidden spoiler Update'),
      ]);
      final runtime = _runtime();
      addTearDown(runtime.dispose);

      await tester.pumpWidget(
        FollowUpdatesScope(
          runtime: runtime,
          child: FavoritesScope(
            manager: favorites,
            child: const MaterialApp(home: FollowUpdatesPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(KeywordHiddenNotice), findsWidgets);
      expect(find.byIcon(Icons.clear_all), findsOneWidget);

      await tester.tap(find.byIcon(Icons.clear_all));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Mark all visible updates as read? Hidden updates will be kept.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      expect(favorites.markedReadBatches, hasLength(1));
      expect(favorites.markedReadBatches.single.map((c) => c.id), ['1']);
      expect(
        favorites.comics.firstWhere((c) => c.id == '2').hasNewUpdate,
        isTrue,
      );
    },
  );

  testWidgets(
    'FollowUpdatesPage hides Mark all as read when all updates are keyword-hidden',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final favorites = _FakeFavorites([_comic('1', 'Hidden spoiler Update')]);
      final runtime = _runtime();
      addTearDown(runtime.dispose);

      await tester.pumpWidget(
        FollowUpdatesScope(
          runtime: runtime,
          child: FavoritesScope(
            manager: favorites,
            child: const MaterialApp(home: FollowUpdatesPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.clear_all), findsNothing);
      expect(find.text('No updates found'), findsNothing);
      expect(find.byType(KeywordHiddenNotice), findsWidgets);
    },
  );
}
