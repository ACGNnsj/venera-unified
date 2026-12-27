import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart' as archive;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/features/local_comics/import_export/cbz.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/features/reader/brightness.dart';
import 'package:venera_unified/features/reader/comic_image.dart';
import 'package:venera_unified/features/reader/continuous_view.dart';
import 'package:venera_unified/features/reader/display_image_provider.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/foundation/selection_operation.dart';
import 'package:venera_unified/features/comic_source/models.dart';
import 'package:venera_unified/features/reader/reader_page.dart';
import 'package:venera_unified/features/reader/scaffold.dart';
import 'package:venera_unified/features/reader/chapters.dart';
import 'package:venera_unified/features/reader/settings_panel.dart';
import 'package:venera_unified/routing/settings.dart' show ReaderSettings;
import 'package:venera_unified/features/comic_source/comic_source_api.dart'
    show ComicSourceManager, configureComicSourceRegistry;
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/cache_manager.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/network/images.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/foundation/reader_settings.dart' as preferences;

import 'support/reader_integration_fixture.dart';

class _RetrySourceType extends ReaderFixtureOtherComicType {
  bool registered = true;

  @override
  String get sourceKey {
    if (!registered) throw StateError('Source temporarily removed');
    return super.sourceKey;
  }
}

void main() {
  setUpReaderIntegration();

  for (final mode in [
    ReaderMode.galleryLeftToRight,
    ReaderMode.continuousTopToBottom,
  ]) {
    testWidgets(
      'source retry preference survives failures and rebuilds in ${mode.key}',
      (tester) async {
        final fixture = await ReaderIntegrationFixture.create(
          tester,
          imageCount: 1,
        );
        final manager = ComicSourceManager();
        final type = _RetrySourceType();
        final source = ReaderFixturePagesSource(
          (_, _) async => const Res(['failed-page']),
        );
        configureComicSourceRegistry(
          all: manager.all,
          find: (key) => key == source.key ? source : manager.find(key),
          fromIntKey: (key) =>
              key == type.value ? source : manager.fromIntKey(key),
          isEmpty: () => false,
        );
        addTearDown(
          () => configureComicSourceRegistry(
            all: manager.all,
            find: manager.find,
            fromIntKey: manager.fromIntKey,
            isEmpty: () => manager.isEmpty,
          ),
        );
        var loads = 0;
        ImageDownloader.configureSourceImageLoading(
          comicImageLoadingConfig: (_, _, _, _) {
            loads++;
            throw TimeoutException('offline request $loads');
          },
        );
        try {
          final settings = appdata.settings;
          settings['readerMode'] = mode.key;
          settings.setSourceImageAutoRetry(source.key, false);
          await fixture.mount(
            tester,
            pushed: false,
            waitForImage: false,
            comicType: type,
          );
          final reader = fixture.readerKey.currentState!;
          final retry = find.text('Retry');
          await pumpReaderUntil(tester, () => retry.evaluate().isNotEmpty);
          expect(loads, 1);
          type.registered = false;
          settings.setSourceImageAutoRetry('different', false);
          type.registered = true;
          reader.update();
          await tester.pump(const Duration(seconds: 5));
          expect(retry, findsOneWidget);
          expect(loads, 1);
          settings.setSourceImageAutoRetry(source.key, true);
          await tester.pump(const Duration(seconds: 5));
          expect(loads, 1);
          await tester.tap(retry);
          final pending = find.text(
            'Image failed to load. Retrying automatically.',
          );
          await pumpReaderUntil(tester, () => pending.evaluate().isNotEmpty);
          expect(loads, 2);
          settings.setSourceImageAutoRetry(source.key, false);
          await tester.pump(const Duration(seconds: 5));
          expect(loads, 2);
          expect(pending, findsNothing);
          await tester.tap(retry);
          await pumpReaderUntil(
            tester,
            () =>
                find.textContaining('offline request 3').evaluate().isNotEmpty,
          );
          await tester.pump(const Duration(seconds: 5));
          expect(loads, 3);
          expect(tester.takeException(), isNull);
        } finally {
          type.registered = true;
          ImageDownloader.configureSourceImageLoading();
          // The fixture deletes the temporary directory containing cache.db.
          await CacheManager.instance?.dispose();
          await fixture.dispose(tester);
        }
      },
    );
  }

  testWidgets(
    'chapter boundary toggle updates the live reader and survives serialized settings',
    (tester) async {
      final previous = appdata.settings['showChapterDividers'];
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        appdata.settings['readerMode'] = ReaderMode.waterfallTopToBottom.key;
        appdata.settings['showChapterDividers'] = true;
        await fixture.mount(tester, pushed: false);
        final reader = fixture.readerKey.currentState!;
        final initialPage = reader.page;
        final shell = tester.state<ReaderScaffoldState>(
          find.byType(ReaderScaffold),
        );
        shell.openSetting();
        await tester.pumpAndSettle();
        final label = find.text('Show chapter boundary hints');
        await tester.scrollUntilVisible(
          label,
          250,
          scrollable: find
              .descendant(
                of: find.byType(ReaderSettingsPanel),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        final row = find
            .ancestor(of: label, matching: find.byType(ListTile))
            .first;
        final toggle = find.descendant(of: row, matching: find.byType(Switch));
        expect(tester.widget<Switch>(toggle).value, isTrue);
        await tester.tap(toggle);
        final stored = File('${fixture.directory.path}/appdata.json');
        await pumpReaderUntil(
          tester,
          () =>
              stored.existsSync() &&
              (jsonDecode(stored.readAsStringSync())
                      as Map)['settings']['showChapterDividers'] ==
                  false,
        );
        await pumpReaderUntil(
          tester,
          () => !tester
              .widget<ReaderContinuousView>(find.byType(ReaderContinuousView))
              .data
              .showChapterDividers,
        );
        final data = jsonDecode(stored.readAsStringSync()) as Map;
        expect(
          preferences.ReaderSettings.resolve(
            global: data['settings'],
          ).showChapterDividers,
          isFalse,
        );
        expect(reader.preferences.showChapterDividers, isFalse);
        expect(
          tester
              .widget<ReaderContinuousView>(find.byType(ReaderContinuousView))
              .data
              .showChapterDividers,
          isFalse,
        );
        expect(reader.page, initialPage);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
        appdata.settings['showChapterDividers'] = previous;
      }
    },
  );

  testWidgets(
    'page layout keeps live scope fallback and rejects old requests',
    (tester) async {
      tester.view.physicalSize = const Size(400, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final settings = appdata.settings;
      final previous = {
        for (final key in [
          'deviceId',
          'deviceSpecificSettings',
          'comicSpecificSettings',
        ])
          key: settings[key],
      };
      final fixture = await ReaderIntegrationFixture.create(
        tester,
        imageCount: 12,
      );
      try {
        settings['readerMode'] = ReaderMode.galleryLeftToRight.key;
        settings['readerScreenPicNumberForPortrait'] = 1;
        settings['readerScreenPicNumberForLandscape'] = 2;
        settings['showSingleImageOnFirstPage'] = false;
        settings['deviceId'] = 'layout-178';
        settings['deviceSpecificSettings'] = {
          'layout-178': {
            'enabled': true,
            'readerScreenPicNumberForPortrait': 2,
            'readerScreenPicNumberForLandscape': 3,
          },
        };
        settings['comicSpecificSettings'] = {};
        await fixture.mount(tester, pushed: false);
        final reader = fixture.readerKey.currentState!;
        final oldProgress = reader.createProgressRequest();
        final oldFavorite = reader.createImageFavoriteQuery()!;
        expect(reader.pageLayout.imagesPerPage, 2);
        settings['comicSpecificSettings'] = {
          '${reader.cid}@${reader.type.sourceKey}': {
            'enabled': true,
            'readerScreenPicNumberForPortrait': 4,
            'readerScreenPicNumberForLandscape': 5,
            'showSingleImageOnFirstPage': true,
          },
        };
        expect(reader.pageLayout.imagesPerPage, 4);
        expect(reader.pageLayout.singleImageOnFirstPage, isTrue);
        final currentPage = reader.page;
        expect(oldProgress.selectPage(2), isFalse);
        expect(reader.page, currentPage);
        expect(oldFavorite.isCurrent(), isFalse);
        settings.setReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'enabled',
          false,
        );
        expect(reader.pageLayout.imagesPerPage, 2);
        expect(reader.pageLayout.singleImageOnFirstPage, isFalse);
        settings.setDeviceReaderSetting('enabled', false);
        expect(reader.pageLayout.imagesPerPage, 1);
        settings.setDeviceReaderSetting('enabled', true);
        settings.setDeviceReaderSetting(
          'readerScreenPicNumberForPortrait',
          'broken',
        );
        expect(reader.pageLayout.imagesPerPage, 1);
        tester.view.physicalSize = const Size(600, 400);
        await tester.pump();
        expect(reader.pageLayout.imagesPerPage, 3);
        settings.setReaderSetting(
          reader.cid,
          reader.type.sourceKey,
          'enabled',
          true,
        );
        expect(reader.pageLayout.imagesPerPage, 5);
        expect(reader.pageLayout.singleImageOnFirstPage, isTrue);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
        previous.forEach((key, value) => settings[key] = value);
      }
    },
  );

  testWidgets(
    'enabling crop in an imported ZIP waterfall applies to every page',
    (tester) async {
      tester.view.physicalSize = const Size(400, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture = await ReaderIntegrationFixture.create(
        tester,
        imageCount: 8,
      );
      try {
        final page = img.Image(width: 100, height: 160, numChannels: 4);
        img.fill(page, color: img.ColorRgba8(255, 255, 255, 255));
        img.fillRect(
          page,
          x1: 10,
          y1: 0,
          x2: 87,
          y2: 159,
          color: img.ColorRgba8(32, 64, 96, 255),
        );
        final bytes = img.encodePng(page);
        final contents = archive.Archive();
        for (var i = 1; i <= 8; i++) {
          contents.addFile(
            archive.ArchiveFile('wrapped/$i.png', bytes.length, bytes),
          );
        }
        final input = File('${fixture.directory.path}/crop-pages.zip')
          ..writeAsBytesSync(archive.ZipEncoder().encodeBytes(contents));
        final imported = (await tester.runAsync(
          () => CBZ.import(
            input,
            registerComic: (comic) => LocalManager().add(comic, comic.id),
          ),
        ))!;
        appdata.settings['readerMode'] = ReaderMode.waterfallTopToBottom.key;
        appdata.settings['readerSideMargin'] = 0;
        appdata.settings['cropWhiteBorders'] = false;
        await fixture.mount(
          tester,
          pushed: false,
          comicId: imported.id,
          chapters: imported.chapters,
          savedHistory: readerResumeHistory(maxPage: 8)..id = imported.id,
        );
        final shell = tester.state<ReaderScaffoldState>(
          find.byType(ReaderScaffold),
        );
        shell.openSetting();
        await tester.pumpAndSettle();
        final cropSetting = find.byWidgetPredicate(
          (widget) =>
              widget is SwitchSetting &&
              widget.settingKey == 'cropWhiteBorders',
        );
        await tester.scrollUntilVisible(
          cropSetting,
          250,
          scrollable: find
              .descendant(
                of: find.byType(ReaderSettingsPanel),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.ensureVisible(cropSetting);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: cropSetting, matching: find.byType(Switch)),
        );
        await pumpReaderUntil(
          tester,
          () =>
              fixture.readerKey.currentState!.preferences.cropWhiteBorders &&
              !tester
                  .state<SettingsSaveState<SwitchSetting>>(cropSetting)
                  .savingSettings,
        );
        Navigator.of(tester.element(cropSetting)).pop();
        await pumpReaderUntil(
          tester,
          () => find.byType(ReaderSettingsPanel).evaluate().isEmpty,
        );
        if (shell.isOpen) shell.openOrClose();
        await tester.pump();
        final scrollable = find
            .descendant(
              of: find.byType(ReaderContinuousView),
              matching: find.byType(Scrollable),
            )
            .first;
        for (var i = 1; i <= 8; i++) {
          final image = find.byWidgetPredicate(
            (widget) =>
                widget is ComicImage &&
                widget.image is ReaderDisplayImageProvider &&
                (widget.image as ReaderDisplayImageProvider).image.imageKey
                    .replaceAll('\\', '/')
                    .endsWith('/$i.png'),
          );
          await tester.scrollUntilVisible(image, 250, scrollable: scrollable);
          await pumpReaderUntil(tester, () {
            final size = tester.getSize(image);
            return (size.height / size.width - 160 / 82).abs() < 0.001;
          });
        }
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets('current page keeps the saved dimming value after preview ends', (
    tester,
  ) async {
    final fixture = await ReaderIntegrationFixture.create(tester);
    final gate = Completer<void>();
    Future<void>? exclusive;
    try {
      appdata.settings['readerBrightnessEnabled'] = true;
      appdata.settings['readerBrightness'] = 60;
      await fixture.mount(tester, pushed: false);
      final reader = fixture.readerKey.currentState!;
      final viewport = reader.imageViewController;
      final shell = tester.state<ReaderScaffoldState>(
        find.byType(ReaderScaffold),
      );
      shell.openOrClose();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Reader brightness'));
      await tester.pumpAndSettle();
      exclusive = AppDataOperations.instance.run(() => gate.future);
      tester.widget<Slider>(find.byType(Slider).last).onChanged!(30);
      await tester.pump();
      expect(
        tester
            .widget<ReaderBrightnessOverlay>(
              find.byType(ReaderBrightnessOverlay),
            )
            .brightness,
        30,
      );
      gate.complete();
      await pumpReaderUntil(
        tester,
        () =>
            reader.preferences.readerBrightness == 30 &&
            tester.widget<Slider>(find.byType(Slider).last).value == 30,
      );
      var saved = false;
      final saving = appdata.saveData(false).then((_) => saved = true);
      await pumpReaderUntil(tester, () => saved);
      await saving;
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<ReaderBrightnessOverlay>(
              find.byType(ReaderBrightnessOverlay),
            )
            .brightness,
        30,
      );
      expect(reader.imageViewController, same(viewport));
      expect(reader.page, 1);
      expect(tester.takeException(), isNull);
    } finally {
      if (!gate.isCompleted) gate.complete();
      await tester.pump();
      if (exclusive != null) await tester.runAsync(() => exclusive!);
      await fixture.dispose(tester);
    }
  });

  testWidgets('settings panel applies mode to its original reader', (
    tester,
  ) async {
    final fixture = await ReaderIntegrationFixture.create(tester);
    try {
      await fixture.mount(tester, pushed: false);
      final reader = fixture.readerKey.currentState!;
      final shell = tester.state<ReaderScaffoldState>(
        find.byType(ReaderScaffold),
      );
      shell.openSetting();
      await tester.pumpAndSettle();
      final panel = tester.widget<ReaderSettingsPanel>(
        find.byType(ReaderSettingsPanel),
      );
      final settings = tester.widget<ReaderSettings>(
        find.byType(ReaderSettings),
      );
      expect(panel.work, same(reader.imageWork));
      expect(settings.comicId, 'book');
      expect(settings.comicSource, 'local');
      appdata.settings['readerMode'] = ReaderMode.continuousTopToBottom.key;
      settings.onChanged!('readerMode');
      await tester.pumpAndSettle();
      expect(reader.mode, ReaderMode.continuousTopToBottom);
      expect(settings.currentReaderMode!(), reader.mode.key);
      expect(tester.takeException(), isNull);
    } finally {
      await fixture.dispose(tester);
    }
  });

  testWidgets('reader chapter drawer filters persisted read chapters', (
    tester,
  ) async {
    final fixture = await ReaderIntegrationFixture.create(tester);
    try {
      final saved = readerResumeHistory()..readEpisode.add('2');
      await fixture.mount(
        tester,
        pushed: false,
        savedHistory: saved,
        chapters: const ComicChapters({
          'one': 'Current chapter',
          'two': 'Previously read',
          'three': 'Never read',
        }),
      );
      final shell = tester.state<ReaderScaffoldState>(
        find.byType(ReaderScaffold),
      );
      shell.openChapterDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilterChip, 'Unread'));
      await tester.pumpAndSettle();
      expect(find.text('Previously read'), findsNothing);
      expect(find.text('Never read'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await fixture.dispose(tester);
    }
  });

  testWidgets('chapter drawer routes repeated IDs to their flattened chapter', (
    tester,
  ) async {
    final fixture = await ReaderIntegrationFixture.create(tester);
    try {
      await fixture.mount(
        tester,
        pushed: true,
        chapters: const ComicChapters.grouped({
          'First volume': {'one': 'First chapter'},
          'Second volume': {'one': 'Second chapter'},
        }),
      );
      final shell = tester.state<ReaderScaffoldState>(
        find.byType(ReaderScaffold),
      );
      shell.openChapterDrawer();
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.download_done_rounded), findsOneWidget);
      await tester.tap(find.text('Second volume'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Second chapter'));
      await tester.pump();
      expect(fixture.readerKey.currentState!.chapter, 2);
      expect(find.byType(ReaderChaptersView), findsNothing);
      expect(tester.takeException(), isNull);
    } finally {
      await fixture.dispose(tester);
    }
  });

  testWidgets(
    'old menu cannot select replacement chapter data or dismiss new menu',
    (tester) async {
      final fixture = await ReaderIntegrationFixture.create(tester);
      try {
        const original = ComicChapters.grouped({
          'Volume': {'one': 'Original chapter'},
        });
        const replacement = ComicChapters.grouped({
          'Volume': {'one': 'Replacement chapter'},
        });
        await fixture.mount(tester, pushed: false, chapters: original);
        var shell = tester.state<ReaderScaffoldState>(
          find.byType(ReaderScaffold),
        );
        shell.openChapterDrawer();
        await tester.pumpAndSettle();
        final old = tester.widget<ReaderChaptersView>(
          find.byType(ReaderChaptersView),
        );
        final request = fixture.readerKey.currentState!.createChapterMenu()!;
        await fixture.mount(tester, pushed: false, chapters: replacement);
        expect(request.select(1), isFalse);
        old.onSelect(1);
        await tester.pumpAndSettle();
        shell = tester.state<ReaderScaffoldState>(find.byType(ReaderScaffold));
        shell.openChapterDrawer();
        await tester.pumpAndSettle();
        old.onSelect(1);
        old.onClose();
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(ReaderChaptersView),
            matching: find.text('Replacement chapter'),
          ),
          findsOneWidget,
        );
        expect(fixture.readerKey.currentState!.chapter, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await fixture.dispose(tester);
      }
    },
  );

  testWidgets('chapter requests reject mutated maps and final session close', (
    tester,
  ) async {
    final fixture = await ReaderIntegrationFixture.create(tester);
    final registry = SelectionTaskRegistry();
    try {
      final chapters = {'one': 'Original chapter'};
      await fixture.mount(
        tester,
        pushed: false,
        withWindow: false,
        registry: registry,
        chapters: ComicChapters(chapters),
      );
      final reader = fixture.readerKey.currentState!;
      final original = reader.createChapterMenu()!;
      chapters['one'] = 'Edited chapter';
      expect(original.select(1), isFalse);
      final current = reader.createChapterMenu()!;
      final closing = registry.closeAndWait();
      expect(reader.createChapterMenu(), isNull);
      expect(current.select(1), isFalse);
      await tester.pump();
      await closing;
      expect(tester.takeException(), isNull);
    } finally {
      await fixture.dispose(tester);
    }
  });
}
