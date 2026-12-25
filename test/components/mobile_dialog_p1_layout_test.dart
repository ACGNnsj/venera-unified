import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/pattern_lock.dart';
import 'package:venera_unified/components/pin_pad.dart';
import 'package:venera_unified/components/toolbox.dart';
import 'package:venera_unified/features/comic_source/source.dart';
import 'package:venera_unified/features/comic_source/source_import_dialog.dart';
import 'package:venera_unified/features/favorites/favorites.dart';
import 'package:venera_unified/features/local_comics/import_export/copy_recovery_dialog.dart';
import 'package:venera_unified/features/reader/border_crop_dialog.dart';
import 'package:venera_unified/features/reader/bottom_actions.dart';
import 'package:venera_unified/features/settings/credential_setup_dialog.dart';
import 'package:venera_unified/features/settings/pin_setup_dialog.dart';
import 'package:venera_unified/features/settings/theme_color_dialog.dart';
import 'package:venera_unified/features/source_migration/source_migration_dialogs.dart';
import 'package:venera_unified/features/sync/comic_archive_batch.dart';
import 'package:venera_unified/features/sync/comic_archive_transfer_dialog.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/dialog_layout.dart';
import 'package:venera_unified/foundation/harmonyos.dart';
import 'package:venera_unified/foundation/reader_border_crop.dart';
import 'package:venera_unified/foundation/res.dart';

import '../support/ui_regression_capture.dart';

Widget _app(
  Widget home, {
  double textScale = 1,
  bool mobileDialogTheme = true,
}) {
  return MaterialApp(
    // A fresh key disposes the previous Navigator, so re-pumping inside one
    // test never keeps an earlier dialog route on top of the new launcher.
    key: UniqueKey(),
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      fontFamily: uiRegressionFont,
      dialogTheme: mobileDialogTheme
          ? const DialogThemeData(insetPadding: mobileDialogInsetPadding)
          : null,
    ),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: home,
  );
}

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

/// Raw system insets, as the engine reports them. They live on the view,
/// not in the widget tree, so page widgets such as Scaffold cannot strip
/// them from the dialog's own metrics.
void _setInsets(
  WidgetTester tester, {
  EdgeInsets padding = EdgeInsets.zero,
  EdgeInsets? viewPadding,
  EdgeInsets viewInsets = EdgeInsets.zero,
}) {
  FakeViewPadding fake(EdgeInsets e) => FakeViewPadding(
    left: e.left,
    top: e.top,
    right: e.right,
    bottom: e.bottom,
  );
  tester.view.padding = fake(padding);
  tester.view.viewPadding = fake(viewPadding ?? padding);
  tester.view.viewInsets = fake(viewInsets);
  addTearDown(tester.view.reset);
}

Widget _launcher(void Function(BuildContext) open) {
  return Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: ElevatedButton(
          onPressed: () => open(context),
          child: const Text('open'),
        ),
      ),
    ),
  );
}

Future<void> _openViaLauncher(WidgetTester tester) async {
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

Rect _dialogPanelRect(WidgetTester tester) {
  final material = find
      .descendant(of: find.byType(Dialog).last, matching: find.byType(Material))
      .first;
  return tester.getRect(material);
}

ComicSource _migrationTarget(String key) => ComicSource(
  'Target \$key',
  key,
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

class _PendingImage extends ImageProvider<_PendingImage> {
  @override
  Future<_PendingImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    _PendingImage key,
    ImageErrorListener handleError,
  ) {
    // Leave the preview unresolved: layout must not depend on decoding.
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadUiRegressionFonts);

  group('dialog layout helpers', () {
    test('mobile dialog theme widens the content area only on mobile', () {
      addTearDown(() => HarmonyOS.debugIsCurrent = null);
      HarmonyOS.debugIsCurrent = false;
      expect(appDialogTheme(), isNull);
      HarmonyOS.debugIsCurrent = true;
      final theme = appDialogTheme();
      expect(theme, isNotNull);
      expect(theme!.insetPadding, mobileDialogInsetPadding);
    });

    test('bounds subtract the keyboard and safe area', () {
      final media = MediaQueryData(
        size: const Size(393, 852),
        viewInsets: const EdgeInsets.only(bottom: 300),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
        padding: const EdgeInsets.only(top: 24),
      );
      // Raw padding already excludes the gesture area the keyboard covers.
      expect(dialogSafeHeight(media), closeTo(852 - 300 - 24, 0.001));
      final bounds = dialogBounds(media, 480, 0.8, cap: 640);
      expect(bounds.maxWidth, 480);
      expect(bounds.maxHeight, closeTo((852 - 300 - 24) * 0.8, 0.001));
      expect(dialogSafeInsetPadding(media).left, 16);
      expect(dialogSafeInsetPadding(media).top, 40);
      expect(dialogSafeInsetPadding(media).bottom, 16);
      // fit within the dialog's available height
      expect(bounds.maxHeight, lessThanOrEqualTo(852 - 300 - 40 - 16));
    });

    test('caps panel height and honors cutout padding', () {
      final tablet = MediaQueryData(
        size: const Size(900, 1200),
        padding: const EdgeInsets.fromLTRB(44, 24, 44, 20),
        viewPadding: const EdgeInsets.fromLTRB(44, 24, 44, 20),
      );
      final bounds = dialogBounds(tablet, 520, 0.8, cap: 640);
      expect(bounds.maxHeight, 640);
      final inset = dialogSafeInsetPadding(tablet, base: 12);
      expect(inset, const EdgeInsets.fromLTRB(56, 36, 56, 32));
    });

    test('dialog metrics keep the Android status-bar fallback', () {
      final raw = MediaQueryData(
        size: const Size(393, 852),
        padding: const EdgeInsets.only(top: 201),
        viewPadding: const EdgeInsets.only(top: 201),
      );
      final restored = normalizeDialogViewMetrics(
        raw,
        restoreAndroidStatusBar: true,
      );
      expect(restored.padding.top, 15);
      expect(restored.viewPadding.top, 15);
      expect(dialogSafeHeight(restored), closeTo(852 - 15, 0.001));

      final unmodified = normalizeDialogViewMetrics(
        raw,
        restoreAndroidStatusBar: false,
      );
      expect(unmodified.padding.top, 201);
    });
  });

  group('credential dialogs', () {
    setUp(() => HarmonyOS.debugIsCurrent = true);
    tearDown(() => HarmonyOS.debugIsCurrent = null);

    testWidgets('PatternSetupDialog fits a 360dp portrait phone', (
      tester,
    ) async {
      await _setSize(tester, const Size(360, 640));
      await tester.pumpWidget(_app(_launcher(PatternSetupDialog.show)));
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final alert = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(alert.scrollable, isTrue);
      expect(alert.insetPadding, mobileDialogInsetPadding);
      final lock = find.byType(PatternLock);
      expect(tester.widget<PatternLock>(lock).size, 240);
      final lockRect = tester.getRect(lock);
      expect(lockRect.width, 240);
      final panel = _dialogPanelRect(tester);
      expect(panel.left, greaterThanOrEqualTo(16 - 0.01));
      expect(panel.right, lessThanOrEqualTo(360 - 16 + 0.01));
      expect(lockRect.left, greaterThanOrEqualTo(panel.left + 24 - 0.01));
      expect(lockRect.right, lessThanOrEqualTo(panel.right - 24 + 0.01));
    });

    testWidgets('PatternSetupDialog shrinks the pad on a very narrow phone', (
      tester,
    ) async {
      await _setSize(tester, const Size(300, 640));
      await tester.pumpWidget(_app(_launcher(PatternSetupDialog.show)));
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final lock = find.byType(PatternLock);
      // 300 - 16*2 (dialog inset) - 24*2 (content padding) = 220.
      expect(tester.widget<PatternLock>(lock).size, 220);
      expect(tester.getSize(lock).width, 220);
      final panel = _dialogPanelRect(tester);
      expect(panel.left, greaterThanOrEqualTo(16 - 0.01));
      expect(panel.right, lessThanOrEqualTo(300 - 16 + 0.01));
    });

    testWidgets(
      'PatternSetupDialog lets a vertical stroke draw instead of scrolling',
      (tester) async {
        await _setSize(tester, const Size(800, 360));
        await tester.pumpWidget(
          _app(_launcher(PatternSetupDialog.show), textScale: 1.4),
        );
        await _openViaLauncher(tester);
        expect(tester.takeException(), isNull);
        final scrollable = tester.state<ScrollableState>(
          find.descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          ),
        );
        // The dialog really overflows, so its scroll view does compete for
        // drags that start on the pad.
        expect(scrollable.position.maxScrollExtent, greaterThan(0));
        final lock = find.byType(PatternLock);
        final rect = tester.getRect(lock);
        expect(rect.width, 240);
        final gesture = await tester.startGesture(
          rect.topLeft + const Offset(40, 40),
        );
        await tester.pump();
        // Dot centers on the 240dp pad sit at 40, 120 and 200. Move in small
        // steps like a finger: a vertical scroll view crosses its 18dp touch
        // slop before a pan recognizer's wider slop would claim the stroke.
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(const Offset(0, 8));
          await tester.pump(const Duration(milliseconds: 16));
        }
        for (var i = 0; i < 20; i++) {
          await gesture.moveBy(const Offset(8, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await gesture.up();
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.text('Draw again to confirm'), findsOneWidget);
        expect(scrollable.position.pixels, 0);
      },
    );

    testWidgets('PinSetupDialog scrolls in landscape with large text', (
      tester,
    ) async {
      await _setSize(tester, const Size(800, 360));
      await tester.pumpWidget(
        _app(
          _launcher((context) => PinSetupDialog.show(context)),
          textScale: 1.6,
        ),
      );
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final alert = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(alert.scrollable, isTrue);
      expect(alert.insetPadding, mobileDialogInsetPadding);
      expect(find.byType(PinPad), findsOneWidget);
      final scrollable = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      );
      expect(scrollable, findsOneWidget);
      final cancel = tester.getRect(find.widgetWithText(TextButton, 'Cancel'));
      expect(cancel.top, greaterThanOrEqualTo(0));
      expect(cancel.bottom, lessThanOrEqualTo(360));
    });

    testWidgets('PasswordSetupDialog keeps actions above the keyboard', (
      tester,
    ) async {
      await _setSize(tester, const Size(393, 852));
      _setInsets(
        tester,
        viewInsets: const EdgeInsets.only(bottom: 300),
        padding: const EdgeInsets.only(top: 24),
      );
      await tester.pumpWidget(
        _app(_launcher(PasswordSetupDialog.show), textScale: 2.2),
      );
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      expect(find.byType(TextField), findsNWidgets(2));
      final confirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Confirm'),
      );
      expect(confirm, findsOneWidget);
      final rect = tester.getRect(confirm);
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(852 - 300));
    });
  });

  testWidgets('pattern setup keeps desktop dialog defaults', (tester) async {
    addTearDown(() => HarmonyOS.debugIsCurrent = null);
    HarmonyOS.debugIsCurrent = false;
    await _setSize(tester, const Size(1024, 768));
    await tester.pumpWidget(
      _app(_launcher(PatternSetupDialog.show), mobileDialogTheme: false),
    );
    await _openViaLauncher(tester);

    expect(tester.takeException(), isNull);
    final alert = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(alert.insetPadding, isNull);
    final panel = _dialogPanelRect(tester);
    expect(panel.left, greaterThanOrEqualTo(40 - 0.01));
    expect(panel.right, lessThanOrEqualTo(1024 - 40 + 0.01));
    expect(tester.widget<PatternLock>(find.byType(PatternLock)).size, 240);
  });

  group('toolbox sheet', () {
    testWidgets('hugs its content above the bottom safe area', (tester) async {
      await _setSize(tester, const Size(393, 851));
      _setInsets(tester, padding: const EdgeInsets.only(top: 24, bottom: 34));
      await tester.pumpWidget(_app(_launcher(showToolbox)));
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final sheet = tester.getRect(
        find
            .ancestor(of: find.text('Tools'), matching: find.byType(Material))
            .first,
      );
      // The old sheet reserved half the screen regardless of content.
      expect(sheet.height, lessThan(851 * 0.4));
      expect(sheet.width, lessThanOrEqualTo(600));
      expect(sheet.bottom, closeTo(851, 0.5));
      final lastAction = tester.getRect(find.text('Image search [SauceNAO]'));
      expect(lastAction.bottom, lessThanOrEqualTo(851 - 34));
    });

    testWidgets('caps height and scrolls in landscape with large text', (
      tester,
    ) async {
      await _setSize(tester, const Size(800, 360));
      await tester.pumpWidget(_app(_launcher(showToolbox), textScale: 2));
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final sheet = tester.getRect(
        find
            .ancestor(of: find.text('Tools'), matching: find.byType(Material))
            .first,
      );
      expect(sheet.height, lessThanOrEqualTo(360 * 0.6 + 0.5));
      expect(sheet.bottom, closeTo(360, 0.5));
    });
  });

  group('mobile controls', () {
    testWidgets('Button raises its minimum height to 40dp on mobile', (
      tester,
    ) async {
      addTearDown(() => HarmonyOS.debugIsCurrent = null);
      Widget button() => _app(
        Scaffold(
          // Unconstrained height lets the button shrink to its own minimum
          // instead of filling the whole Scaffold body.
          body: Center(
            child: UnconstrainedBox(
              child: Button.filled(onPressed: () {}, child: const Text('Tap')),
            ),
          ),
        ),
        mobileDialogTheme: false,
      );

      Size surfaceSize() => tester.getSize(
        find.descendant(
          of: find.byType(Button),
          matching: find.byType(AnimatedContainer),
        ),
      );
      HarmonyOS.debugIsCurrent = false;
      await tester.pumpWidget(button());
      expect(surfaceSize().height, 32);

      HarmonyOS.debugIsCurrent = true;
      await tester.pumpWidget(button());
      // AnimatedContainer eases the minimum height change over 160ms.
      await tester.pumpAndSettle();
      expect(surfaceSize().height, 40);
    });

    testWidgets('mobile Toast lifts above the keyboard', (tester) async {
      addTearDown(() => HarmonyOS.debugIsCurrent = null);
      HarmonyOS.debugIsCurrent = true;
      await _setSize(tester, const Size(393, 851));
      _setInsets(tester, viewInsets: const EdgeInsets.only(bottom: 300));
      final key = GlobalKey<OverlayWidgetState>();
      await tester.pumpWidget(
        _app(
          OverlayWidget(const SizedBox(), key: key),
          mobileDialogTheme: false,
        ),
      );
      key.currentState!.showToast(message: 'Keyboard notice', seconds: 30);
      await tester.pump();

      final toast = tester.getRect(find.text('Keyboard notice'));
      // bottom = max(height * 0.25, keyboard + 24) = 324dp.
      expect(toast.bottom, lessThanOrEqualTo(851 - 324));
      expect(toast.bottom, greaterThan(851 - 324 - 40));
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  });

  group('live keyboard changes', () {
    testWidgets('ContentDialog follows a keyboard that opens after it', (
      tester,
    ) async {
      await _setSize(tester, const Size(393, 851));
      _setInsets(
        tester,
        padding: const EdgeInsets.only(top: 24, bottom: 34),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
      );
      await tester.pumpWidget(
        _app(
          _launcher(
            (context) => showDialog<void>(
              context: context,
              builder: (_) => ContentDialog(
                content: const SizedBox(height: 600, child: Text('body')),
                actions: [
                  TextButton(onPressed: () {}, child: const Text('Save')),
                ],
              ),
            ),
          ),
        ),
      );
      await _openViaLauncher(tester);
      expect(tester.takeException(), isNull);
      final before = tester.getRect(find.text('Save'));
      expect(before.bottom, greaterThan(851 - 300));

      // The engine moves the bottom gesture inset into viewInsets while the
      // keyboard is visible, so padding.bottom drops to zero.
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final after = tester.getRect(find.text('Save'));
      final body = tester.getRect(find.text('body'));
      expect(after.bottom, lessThanOrEqualTo(851 - 300));
      expect(body.top, greaterThanOrEqualTo(48 - 0.01));
    });

    testWidgets('archive transfer dialog resizes when the keyboard opens', (
      tester,
    ) async {
      await _setSize(tester, const Size(393, 852));
      final batch = ComicArchiveBatch(
        items: [ArchiveItem(title: 'Synthetic comic', fileName: 'a.cbz')],
        action: (index, retry, _) async => ArchiveItemState.success,
        errorText: (error) => error.toString(),
      );
      _setInsets(
        tester,
        padding: const EdgeInsets.only(top: 24, bottom: 34),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
      );
      await tester.pumpWidget(
        _app(
          _launcher(
            (context) => showComicArchiveTransferDialog(
              context,
              title: 'Archive to WebDAV',
              batch: batch,
            ),
          ),
        ),
      );
      await _openViaLauncher(tester);
      expect(tester.takeException(), isNull);
      final before = _dialogPanelRect(tester);
      expect(before.height, closeTo((852 - 58) * 0.85, 0.5));

      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final after = _dialogPanelRect(tester);
      // Safe height: 852 - 300 keyboard - 24 status bar (the gesture area is
      // inside the keyboard insets now).
      expect(after.height, closeTo((852 - 300 - 24) * 0.85, 0.5));
      expect(after.bottom, lessThanOrEqualTo(852 - 300));
      expect(after.top, greaterThanOrEqualTo(24));
    });

    testWidgets('source migration dialog resizes when the keyboard opens', (
      tester,
    ) async {
      await _setSize(tester, const Size(393, 852));
      final source = _migrationTarget('target');
      configureComicSourceRegistry(
        all: () => [source],
        find: (key) => key == source.key ? source : null,
        fromIntKey: (key) => key == source.key.hashCode ? source : null,
        isEmpty: () => false,
      );
      addTearDown(() {
        configureComicSourceRegistry(
          all: () => [],
          find: (_) => null,
          fromIntKey: (_) => null,
          isEmpty: () => true,
        );
      });
      _setInsets(
        tester,
        padding: const EdgeInsets.only(top: 24, bottom: 34),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
      );
      final favorite = FavoriteItem(
        id: 's1',
        name: 'My Comic',
        coverPath: 'cover',
        author: 'author',
        type: ComicType.fromKey('jm'),
        tags: const ['tag'],
      );
      await tester.pumpWidget(
        _app(
          _launcher((context) => showSourceMigrationDialog(context, favorite)),
        ),
      );
      await _openViaLauncher(tester);
      expect(tester.takeException(), isNull);
      final before = _dialogPanelRect(tester);
      // The panel fills the safe area minus the 24dp base inset per edge;
      // the Appbar and footer already live inside that bounded panel.
      expect(before.height, closeTo(852 - 24 - 34 - 32, 0.5));

      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final after = _dialogPanelRect(tester);
      expect(after.height, closeTo(852 - 300 - 24 - 32, 0.5));
      expect(after.bottom, lessThanOrEqualTo(852 - 300));
      expect(after.top, greaterThanOrEqualTo(24));
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('custom dialogs', () {
    testWidgets('archive transfer dialog stays above keyboard and safe area', (
      tester,
    ) async {
      await _setSize(tester, const Size(393, 852));
      final batch = ComicArchiveBatch(
        items: [ArchiveItem(title: 'Synthetic comic', fileName: 'a.cbz')],
        action: (index, retry, _) async => ArchiveItemState.success,
        errorText: (error) => error.toString(),
      );
      _setInsets(
        tester,
        viewInsets: const EdgeInsets.only(bottom: 300),
        padding: const EdgeInsets.only(top: 24),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
      );
      await tester.pumpWidget(
        _app(
          _launcher(
            (context) => showComicArchiveTransferDialog(
              context,
              title: 'Archive to WebDAV',
              batch: batch,
            ),
          ),
        ),
      );
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final panel = _dialogPanelRect(tester);
      // The route opts out of SafeArea; the dialog reserves the raw 24dp
      // status inset itself, exactly once.
      // 0.85 * (852 - 300 keyboard - 24 status bar). The gesture inset is
      // covered by the keyboard, so it is not subtracted again.
      expect(panel.height, closeTo((852 - 300 - 24) * 0.85, 0.5));
      expect(panel.bottom, lessThanOrEqualTo(852 - 300 - 12 + 0.01));
      expect(panel.top, greaterThanOrEqualTo(24 + 12 - 0.01));
      // The transfer dialog keeps its original 12dp base margin plus the
      // raw safe-area padding on each side.
      expect(panel.left, greaterThanOrEqualTo(12));
      expect(panel.right, lessThanOrEqualTo(393 - 12));
      final list = tester.widget<ListView>(
        find.descendant(
          of: find.byType(Dialog).last,
          matching: find.byType(ListView),
        ),
      );
      // The route opted out of SafeArea, so the list must not consume the
      // ambient raw padding inside the already-inset panel.
      expect(list.padding, EdgeInsets.zero);
    });

    testWidgets('source migration dialog fits above keyboard and safe area', (
      tester,
    ) async {
      await _setSize(tester, const Size(393, 852));
      final source = _migrationTarget('target');
      configureComicSourceRegistry(
        all: () => [source],
        find: (key) => key == source.key ? source : null,
        fromIntKey: (key) => key == source.key.hashCode ? source : null,
        isEmpty: () => false,
      );
      addTearDown(() {
        configureComicSourceRegistry(
          all: () => [],
          find: (_) => null,
          fromIntKey: (_) => null,
          isEmpty: () => true,
        );
      });
      _setInsets(
        tester,
        viewInsets: const EdgeInsets.only(bottom: 300),
        padding: const EdgeInsets.only(top: 24),
        viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
      );
      final favorite = FavoriteItem(
        id: 's1',
        name: 'My Comic',
        coverPath: 'cover',
        author: 'author',
        type: ComicType.fromKey('jm'),
        tags: const ['tag'],
      );
      await tester.pumpWidget(
        _app(
          _launcher((context) => showSourceMigrationDialog(context, favorite)),
        ),
      );
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final panel = _dialogPanelRect(tester);
      // Safe height is 852 - 300 keyboard - 24 status bar = 528. The dialog's
      // 16dp base inset per edge leaves at most 496dp for the panel, which
      // already contains its Appbar and footer.
      expect(panel.height, closeTo(852 - 300 - 24 - 32, 0.5));
      expect(panel.bottom, lessThanOrEqualTo(852 - 300 - 16 + 0.01));
      expect(panel.top, greaterThanOrEqualTo(24 + 16 - 0.01));
      expect(panel.left, greaterThanOrEqualTo(16));
      expect(panel.right, lessThanOrEqualTo(393 - 16));
      // The outer inset already reserved the 24dp status bar; the inner
      // Appbar must keep its plain 56dp height instead of 56 + 24.
      expect(tester.getSize(find.byType(Appbar)).height, closeTo(56, 0.01));
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'source migration dialog fits a short landscape screen above keyboard',
      (tester) async {
        addTearDown(() => HarmonyOS.debugIsCurrent = null);
        HarmonyOS.debugIsCurrent = true;
        await _setSize(tester, const Size(844, 390));
        final source = _migrationTarget('target');
        configureComicSourceRegistry(
          all: () => [source],
          find: (key) => key == source.key ? source : null,
          fromIntKey: (key) => key == source.key.hashCode ? source : null,
          isEmpty: () => false,
        );
        addTearDown(() {
          configureComicSourceRegistry(
            all: () => [],
            find: (_) => null,
            fromIntKey: (_) => null,
            isEmpty: () => true,
          );
        });
        _setInsets(
          tester,
          viewInsets: const EdgeInsets.only(bottom: 210),
          padding: const EdgeInsets.only(top: 24),
          viewPadding: const EdgeInsets.only(top: 24, bottom: 34),
        );
        final favorite = FavoriteItem(
          id: 's1',
          name: 'My Comic',
          coverPath: 'cover',
          author: 'author',
          type: ComicType.fromKey('jm'),
          tags: const ['tag'],
        );
        await tester.pumpWidget(
          _app(
            _launcher(
              (context) => showSourceMigrationDialog(context, favorite),
            ),
          ),
        );
        await _openViaLauncher(tester);

        // 390 - 210 keyboard - 24 status bar = 156dp safe height. The dialog's
        // 16dp base inset per edge leaves 124dp for Appbar, list and footer.
        expect(tester.takeException(), isNull);
        final panel = _dialogPanelRect(tester);
        expect(panel.height, closeTo(390 - 210 - 24 - 32, 0.5));
        expect(panel.bottom, lessThanOrEqualTo(390 - 210 - 16 + 0.01));
        expect(panel.top, greaterThanOrEqualTo(24 + 16 - 0.01));
        expect(tester.getSize(find.byType(Appbar)).height, closeTo(56, 0.01));
        final listRect = tester.getRect(
          find.descendant(
            of: find.byType(Dialog).last,
            matching: find.byType(ListView),
          ),
        );
        expect(listRect.height, greaterThan(0));
        final cancel = tester.getRect(find.text('Cancel'));
        expect(cancel.top, greaterThanOrEqualTo(panel.top - 0.01));
        expect(cancel.bottom, lessThanOrEqualTo(panel.bottom + 0.01));
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'source migration dialog does not double horizontal cutout insets',
      (tester) async {
        addTearDown(() => HarmonyOS.debugIsCurrent = null);
        HarmonyOS.debugIsCurrent = true;
        await _setSize(tester, const Size(844, 390));
        final source = _migrationTarget('target');
        configureComicSourceRegistry(
          all: () => [source],
          find: (key) => key == source.key ? source : null,
          fromIntKey: (key) => key == source.key.hashCode ? source : null,
          isEmpty: () => false,
        );
        addTearDown(() {
          configureComicSourceRegistry(
            all: () => [],
            find: (_) => null,
            fromIntKey: (_) => null,
            isEmpty: () => true,
          );
        });
        _setInsets(tester, padding: const EdgeInsets.fromLTRB(44, 24, 44, 34));
        final favorite = FavoriteItem(
          id: 's1',
          name: 'My Comic',
          coverPath: 'cover',
          author: 'author',
          type: ComicType.fromKey('jm'),
          tags: const ['tag'],
        );
        await tester.pumpWidget(
          _app(
            _launcher(
              (context) => showSourceMigrationDialog(context, favorite),
            ),
          ),
        );
        await _openViaLauncher(tester);
        expect(tester.takeException(), isNull);
        final panel = _dialogPanelRect(tester);
        final title = tester.getRect(
          find.descendant(of: find.byType(Appbar), matching: find.byType(Text)),
        );
        // The dialog panel already sits inside the 44dp cutout inset via
        // dialogSafeInsetPadding; Appbar must not apply it a second time.
        // Expected title left: 8 spacer + 48 leading button + 16 gap = 72dp.
        expect(title.left, closeTo(panel.left + 72, 1.0));
        tester.state<NavigatorState>(find.byType(Navigator).first).pop();
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('archive transfer dialog caps its width on desktop', (
      tester,
    ) async {
      await _setSize(tester, const Size(1024, 900));
      final batch = ComicArchiveBatch(
        items: [ArchiveItem(title: 'Synthetic comic', fileName: 'a.cbz')],
        action: (index, retry, _) async => ArchiveItemState.success,
        errorText: (error) => error.toString(),
      );
      await tester.pumpWidget(
        _app(
          _launcher(
            (context) => showComicArchiveTransferDialog(
              context,
              title: 'Archive to WebDAV',
              batch: batch,
            ),
          ),
          mobileDialogTheme: false,
        ),
      );
      await _openViaLauncher(tester);

      expect(tester.takeException(), isNull);
      final panel = _dialogPanelRect(tester);
      expect(panel.width, 600);
      expect(panel.height, closeTo(900 * 0.85, 0.5));
    });

    testWidgets('border crop dialog respects cutouts in landscape', (
      tester,
    ) async {
      await _setSize(tester, const Size(844, 390));
      final pending = _PendingImage();
      final crop = ReaderBorderCrop.manual(0.1, 0.2);
      final preview = (page: 0, pageCount: 2, image: (int page) => pending);
      _setInsets(
        tester,
        padding: const EdgeInsets.only(left: 44, right: 44, bottom: 21),
      );
      await tester.pumpWidget(
        _app(
          _launcher(
            (context) => showReaderBorderCropDialog(context, crop, preview),
          ),
          mobileDialogTheme: false,
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
      final panel = _dialogPanelRect(tester);
      expect(panel.left, greaterThanOrEqualTo(44 + 12 - 0.01));
      expect(panel.right, lessThanOrEqualTo(844 - 44 - 12 + 0.01));
      expect(panel.top, greaterThanOrEqualTo(12 - 0.01));
      expect(panel.bottom, lessThanOrEqualTo(390 - 21 - 12 + 0.01));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('width-bounded alert dialogs', () {
    Future<Rect> openAndMeasure(
      WidgetTester tester,
      Widget dialog, {
      required Size size,
      bool mobileTheme = true,
    }) async {
      await _setSize(tester, size);
      await tester.pumpWidget(
        _app(
          _launcher(
            (context) =>
                showDialog<void>(context: context, builder: (_) => dialog),
          ),
          mobileDialogTheme: mobileTheme,
        ),
      );
      await _openViaLauncher(tester);
      expect(tester.takeException(), isNull);
      return _dialogPanelRect(tester);
    }

    testWidgets('reader shortcuts dialog uses phone width without inset 40', (
      tester,
    ) async {
      final panel = await openAndMeasure(
        tester,
        const ReaderShortcutsDialog(),
        size: const Size(360, 640),
      );
      expect(panel.left, greaterThanOrEqualTo(16 - 0.01));
      expect(panel.right, lessThanOrEqualTo(360 - 16 + 0.01));
      expect(panel.width, lessThanOrEqualTo(328 + 0.01));
    });

    testWidgets('recovery dialog shrinks to the phone width', (tester) async {
      final panel = await openAndMeasure(
        tester,
        const ComicCopyRecoveryDialog(
          title: 'My Comic',
          previousFolder: null,
          folders: ['Favorites'],
        ),
        size: const Size(360, 640),
      );
      expect(panel.left, greaterThanOrEqualTo(16 - 0.01));
      expect(panel.right, lessThanOrEqualTo(360 - 16 + 0.01));
      expect(panel.width, lessThanOrEqualTo(328 + 0.01));
    });

    testWidgets('theme color dialog fits a phone screen', (tester) async {
      final panel = await openAndMeasure(
        tester,
        const ThemeColorDialog(initialColor: Color(0xFF336699)),
        size: const Size(360, 640),
      );
      expect(panel.left, greaterThanOrEqualTo(16 - 0.01));
      expect(panel.right, lessThanOrEqualTo(360 - 16 + 0.01));
      expect(panel.width, lessThanOrEqualTo(328 + 0.01));
    });

    testWidgets('source import dialog fits a phone screen', (tester) async {
      final panel = await openAndMeasure(
        tester,
        const SourceImportDialog(),
        size: const Size(360, 640),
      );
      expect(panel.left, greaterThanOrEqualTo(16 - 0.01));
      expect(panel.right, lessThanOrEqualTo(360 - 16 + 0.01));
      expect(panel.width, lessThanOrEqualTo(328 + 0.01));
    });

    testWidgets('desktop keeps the bounded max width instead of screen width', (
      tester,
    ) async {
      final shortcuts = await openAndMeasure(
        tester,
        const ReaderShortcutsDialog(),
        size: const Size(1024, 768),
        mobileTheme: false,
      );
      // The wide test-font title already drives the dialog to 480dp; the
      // content's 400dp cap must not let it grow past that.
      expect(shortcuts.width, lessThanOrEqualTo(480 + 0.01));

      final recovery = await openAndMeasure(
        tester,
        const ComicCopyRecoveryDialog(
          title: 'My Comic',
          previousFolder: null,
          folders: ['Favorites'],
        ),
        size: const Size(1024, 768),
        mobileTheme: false,
      );
      // 440dp content cap + 48dp content padding.
      expect(recovery.width, lessThanOrEqualTo(488 + 0.01));
      expect(recovery.width, greaterThanOrEqualTo(480));
    });
  });
}
