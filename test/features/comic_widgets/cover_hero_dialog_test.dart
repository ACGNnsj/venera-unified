import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:venera_unified/features/comic_source/models.dart';
import 'package:venera_unified/features/comic_widgets/comic_list.dart';
import 'package:venera_unified/features/comic_widgets/comic_tile.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Regression coverage for the unified equivalent of upstream
/// CyrilPeng/Venera-Next e31225c7
/// ("fix(keywords): 同步主线并补齐封面功能四语验证").
///
/// Only the cover behaviour is taken from that merge: every cover entry keeps
/// its own hero identity (duplicates included) and a cover opened from the
/// keyword hidden-reason dialog pushes the details page above that dialog.
void main() {
  setUpAll(() async {
    await AppTranslation.init();
  });

  Comic comic(String title) =>
      Comic(title, '', title, null, null, '', 'webdav_library', null, null);

  MemoryImage memoryImage() => MemoryImage(
    Uint8List.fromList(image.encodePng(image.Image(width: 8, height: 12))),
  );

  Directory prepare() {
    final root = Directory.systemTemp.createTempSync('cover-hero-dialog-');
    App.dataPath = root.path;
    appdata.settings['language'] = 'en-US';
    appdata.settings['disableSyncFields'] = '';
    appdata.settings['blockedWords'] = <String>[];
    appdata.settings['blockedCommentWords'] = <String>[];
    appdata.settings['blockedWordRules'] = <String, String>{};
    appdata.settings['blockedCommentWordRules'] = <String, String>{};
    addTearDown(() async {
      App.dataPath = Directory.systemTemp.path;
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    return root;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  void resetComicWidgets(WidgetTester tester) {
    tester.binding.imageCache.clear();
    tester.binding.imageCache.clearLiveImages();
    configureComicWidgets();
  }

  testWidgets('duplicate entries keep distinct cover hero identities', (
    tester,
  ) async {
    prepare();
    configureComicWidgets(tileImageProviderResolver: (_) => memoryImage());
    addTearDown(() => resetComicWidgets(tester));
    final entry = comic('Shared');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              SliverGridComics(comics: [entry, entry]),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final heroes = tester.widgetList<Hero>(find.byType(Hero));
    expect(heroes, hasLength(2));
    expect(heroes.map((hero) => hero.tag).toSet(), hasLength(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'a cover in the hidden-reason dialog opens the details page above it',
    (tester) async {
      prepare();
      final opened = <String>[];
      final detailTaps = <String>[];
      configureComicWidgets(
        tileImageProviderResolver: (_) => memoryImage(),
        comicPageBuilder:
            ({
              required id,
              required sourceKey,
              cover,
              title,
              heroID,
              required useListCover,
            }) {
              opened.add(id);
              return Scaffold(
                body: GestureDetector(
                  onTap: () => detailTaps.add(id),
                  child: Text('detail $id'),
                ),
              );
            },
      );
      addTearDown(() => resetComicWidgets(tester));
      appdata.settings['blockedWords'] = ['bl'];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverGridComics(
                  comics: [comic('black and white'), comic('Other title')],
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('Hidden by keyword filters: 1 comics'));
      final reasons = find.byKey(const ValueKey('keyword-reasons-list'));
      expect(reasons, findsOneWidget);
      await tap(
        tester,
        find.byKey(const ValueKey('keyword-reasons-toggle-covers')),
      );
      const coverKey = ValueKey(
        'keyword-reasons-cover:webdav_library:black and white',
      );
      expect(find.byKey(coverKey), findsOneWidget);
      await tap(tester, find.byKey(coverKey));
      expect(opened, ['black and white']);
      // The details route sits above the dialog: it is visible and still
      // receives taps while the dialog is mounted.
      expect(find.text('detail black and white'), findsOneWidget);
      await tester.tap(find.text('detail black and white'));
      await tester.pumpAndSettle();
      expect(detailTaps, ['black and white']);
      // Pop the details route: the hidden-reason dialog below stayed mounted.
      Navigator.of(tester.element(find.text('detail black and white'))).pop();
      await tester.pumpAndSettle();
      expect(reasons, findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
