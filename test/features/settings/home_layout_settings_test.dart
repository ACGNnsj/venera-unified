import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/settings/home_layout.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/home_layout.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Regression coverage for the unified equivalent of upstream
/// CyrilPeng/Venera-Next 96a4ae9d ("feat(home): 支持自定义首页模块布局").
///
/// The upstream commit shipped the home page layout editor together with its
/// test. The unified tree implements the same behaviour in
/// `HomeLayoutSettings` (lib/features/settings/home_layout.dart) on top of the
/// `homeSections` model (lib/foundation/home_layout.dart). The model itself is
/// covered by test/foundation/home_layout_test.dart; this file locks the
/// settings widget contract: one switch per section, persisted visibility, the
/// reset action, and the final-index `onReorderItem` contract.
void main() {
  List<Map<String, Object?>> storedLayout() {
    final stored = appdata.settings['homeSections'];
    if (stored is! List) return const [];
    return [
      for (final item in stored)
        if (item is Map)
          {'id': item['id'], 'visible': item['visible'] != false},
    ];
  }

  List<String> storedIds() => [
    for (final record in storedLayout()) '${record['id']}',
  ];

  Directory prepare() {
    final root = Directory.systemTemp.createTempSync('home-layout-settings-');
    App.dataPath = root.path;
    appdata.settings['homeSections'] = <Object?>[];
    addTearDown(() async {
      App.dataPath = Directory.systemTemp.path;
      // saveHomeLayout persists asynchronously; let the write drain before the
      // temporary directory disappears.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    return root;
  }

  Future<void> pumpSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: HomeLayoutSettings()));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Finder tileOf(String id) => find.byKey(ValueKey(id));

  Finder switchOf(String id) =>
      find.descendant(of: tileOf(id), matching: find.byType(Switch));

  /// Drags a section down by [factor] tile heights. The reorder callback
  /// reports the insertion index before the dragged item is removed, so a
  /// one-slot drag has to end up as a plain swap.
  Future<void> dragSection(
    WidgetTester tester,
    String id,
    double factor,
  ) async {
    final tile = tileOf(id);
    final handle = find.descendant(
      of: tile,
      matching: find.byIcon(Icons.drag_indicator),
    );
    final tileRect = tester.getRect(tile);
    final handleRect = tester.getRect(handle);
    final distance = tileRect.height * factor;
    final gesture = await tester.startGesture(handleRect.center);
    await tester.pump();
    for (var step = 0; step < 12; step++) {
      await gesture.moveBy(Offset(0, distance / 12));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  testWidgets('every home section gets a visibility switch', (tester) async {
    prepare();
    await pumpSettings(tester);
    expect(find.byType(Switch), findsNWidgets(kHomeSections.length));
    for (final meta in kHomeSections) {
      expect(switchOf(meta.id), findsOneWidget);
      expect(
        find.descendant(
          of: tileOf(meta.id),
          matching: find.text(meta.titleKey.tl),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('hiding a section persists the layout', (tester) async {
    prepare();
    await pumpSettings(tester);
    await tap(tester, switchOf('history'));
    final records = storedLayout();
    expect(records.length, kHomeSections.length);
    expect(
      records.firstWhere((record) => record['id'] == 'history')['visible'],
      isFalse,
    );
    expect(records.where((record) => record['visible'] == false).length, 1);
    expect(tester.widget<Switch>(switchOf('history')).value, isFalse);
  });

  testWidgets('reset restores the default order and visibility', (
    tester,
  ) async {
    prepare();
    await pumpSettings(tester);
    await tap(tester, switchOf('history'));
    await dragSection(tester, 'search', 1.0);
    await tap(tester, find.byIcon(Icons.restart_alt));
    expect(storedIds(), [for (final meta in kHomeSections) meta.id]);
    expect(storedLayout().every((record) => record['visible'] == true), isTrue);
    expect(tester.widget<Switch>(switchOf('history')).value, isTrue);
  });

  testWidgets('dragging a section down swaps it with the next one', (
    tester,
  ) async {
    prepare();
    await pumpSettings(tester);
    await dragSection(tester, 'search', 1.0);
    expect(storedIds(), [
      'sync',
      'search',
      'random',
      'history',
      'readLater',
      'translatedComics',
      'local',
      'followUpdates',
      'comicSource',
      'imageFavorites',
    ]);
    expect(
      tester.getTopLeft(tileOf('sync')).dy <
          tester.getTopLeft(tileOf('search')).dy,
      isTrue,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('toggling thumbnails persists independently and resets', (
    tester,
  ) async {
    prepare();
    await pumpSettings(tester);
    final thumbToggle = find.byKey(const ValueKey('thumbnails-history'));
    expect(thumbToggle, findsOneWidget);
    expect(find.byKey(const ValueKey('thumbnails-search')), findsNothing);

    await tap(tester, thumbToggle);
    expect(
      normalizeHomeLayout()
          .firstWhere((config) => config.id == 'history')
          .showThumbnails,
      isFalse,
    );

    // Hiding the section keeps its thumbnail preference intact.
    await tap(tester, switchOf('history'));
    final hidden = normalizeHomeLayout().firstWhere(
      (config) => config.id == 'history',
    );
    expect(hidden.visible, isFalse);
    expect(hidden.showThumbnails, isFalse);

    await tap(tester, find.byIcon(Icons.restart_alt));
    final reset = normalizeHomeLayout().firstWhere(
      (config) => config.id == 'history',
    );
    expect(reset.visible, isTrue);
    expect(reset.showThumbnails, isTrue);
  });
}
