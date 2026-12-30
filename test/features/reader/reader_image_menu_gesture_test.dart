import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/gesture.dart';
import 'package:venera_unified/features/reader/gesture_port.dart';
import 'package:venera_unified/features/reader/gesture_request.dart';
import 'package:venera_unified/features/reader/image_export.dart';
import 'package:venera_unified/features/reader/image_position.dart';
import 'package:venera_unified/features/reader/image_read.dart';
import 'package:venera_unified/features/reader/reader_viewport.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/foundation/reader_settings.dart';

class _TestViewport implements ReaderImageViewController {
  @override
  bool handleOnTap(Offset point) => false;

  @override
  void handleDoubleTap(Offset point) {}

  @override
  void handleLongPressDown(Offset point) {}

  @override
  void handleLongPressUp(Offset point) {}

  @override
  Future<Uint8List?> getImageByOffset(Offset point) async => Uint8List(0);

  @override
  ReaderImageRead getImageReadByOffset(Offset point) => ReaderImageRead(
    address: const ReaderImageAddress(
      imageKey: 'image',
      sourceKey: 'source',
      comicId: 'book',
      chapterId: 'chapter',
    ),
    imageNumber: 1,
    readBytes: (_) => getImageByOffset(point),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('ReaderSettings resolves menu longPressAction and imageMenuHaptics', () {
    final defaults = ReaderSettings.resolve(global: {});
    expect(defaults.longPressAction, 'zoom');
    expect(defaults.imageMenuHaptics, isTrue);

    final custom = ReaderSettings.resolve(
      global: {'longPressAction': 'menu', 'imageMenuHaptics': false},
    );
    expect(custom.longPressAction, 'menu');
    expect(custom.imageMenuHaptics, isFalse);
  });

  Widget buildDetector({
    required ImageWork work,
    required ValueNotifier<int> changes,
    required Object identity,
    required List<String> calls,
    required bool haptics,
    bool? isMobileOverride,
  }) {
    final viewport = _TestViewport();
    return MaterialApp(
      home: Scaffold(
        body: SizedBox.expand(
          child: ReaderGestureDetector(
            imageWork: work,
            changes: changes,
            createRequest: () => ReaderGestureRequest(
              identity: identity,
              isCurrent: () => true,
              viewport: viewport,
              imageSelection: (image) => ReaderImageSelection(
                imageKey: image.address.imageKey,
                sourceKey: 'source',
                comicId: image.address.comicId,
                chapterId: image.address.chapterId,
                title: 'Book',
                chapter: 1,
                imageNumber: image.imageNumber,
              ),
              preferences: ReaderSettings.resolve(
                global: {
                  'enableDoubleTapToZoom': false,
                  'enableTapToTurnPages': true,
                  'longPressAction': 'menu',
                  'imageMenuHaptics': haptics,
                },
              ),
              vertical: false,
              reversed: false,
              onCommentsPage: false,
              canUseImage: true,
              turnPage: (forward) => calls.add(forward ? 'next' : 'prev'),
              turnWheel: (_) {},
              toggleAutomaticReading: () {},
              stopAutomaticReading: () {},
              acquirePause: () => () {},
              fullscreen: () {},
              exit: () async {},
            ),
            onPortChanged: (ReaderGesturePort _, bool _) {},
            isMenuOpen: () => false,
            isMenuLocked: () => false,
            toggleMenu: () => calls.add('menu'),
            openSettings: () {},
            openChapters: () {},
            isMobileOverride: isMobileOverride,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'long press menu opens on release after 700ms without also turning page',
    (tester) async {
      final work = ImageWork();
      final changes = ValueNotifier(0);
      final calls = <String>[];
      addTearDown(changes.dispose);
      await tester.pumpWidget(
        buildDetector(
          work: work,
          changes: changes,
          identity: Object(),
          calls: calls,
          haptics: true,
        ),
      );

      final point = const Offset(700, 300);
      final finger = await tester.startGesture(point);
      await finger.moveBy(const Offset(4, 4));
      await tester.pump(const Duration(milliseconds: 699));
      expect(find.text('Save Image'), findsNothing);

      await tester.pump(const Duration(milliseconds: 50));
      // Still held: menu waits for release.
      expect(find.text('Save Image'), findsNothing);

      await finger.up();
      await tester.pumpAndSettle();
      expect(find.text('Save Image'), findsOneWidget);
      expect(calls, isEmpty);
    },
  );

  testWidgets('moving past slop cancels a ready image menu', (tester) async {
    final work = ImageWork();
    final changes = ValueNotifier(0);
    final calls = <String>[];
    addTearDown(changes.dispose);
    await tester.pumpWidget(
      buildDetector(
        work: work,
        changes: changes,
        identity: Object(),
        calls: calls,
        haptics: true,
      ),
    );

    final finger = await tester.startGesture(const Offset(400, 300));
    await tester.pump(const Duration(milliseconds: 750));
    await finger.moveBy(const Offset(20, 0));
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('Save Image'), findsNothing);
  });

  testWidgets(
    'haptic feedback fires once when enabled and is skipped when disabled',
    (tester) async {
      final impacts = <Object?>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'HapticFeedback.vibrate') {
              impacts.add(call.arguments);
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final work = ImageWork();
      final changes = ValueNotifier(0);
      addTearDown(changes.dispose);

      // Enabled on mobile: fires lightImpact once when ready.
      await tester.pumpWidget(
        buildDetector(
          work: work,
          changes: changes,
          identity: Object(),
          calls: [],
          haptics: true,
          isMobileOverride: true,
        ),
      );
      final g0 = await tester.startGesture(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 750));
      expect(impacts, ['HapticFeedbackType.lightImpact']);
      await g0.up();
      await tester.pumpAndSettle();

      // Dismiss the opened menu before testing disabled haptics.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      impacts.clear();

      // Disabled on mobile: no haptic.
      await tester.pumpWidget(
        buildDetector(
          work: work,
          changes: changes,
          identity: Object(),
          calls: [],
          haptics: false,
          isMobileOverride: true,
        ),
      );
      final g1 = await tester.startGesture(const Offset(400, 300));
      await tester.pump(const Duration(milliseconds: 750));
      await g1.up();
      await tester.pumpAndSettle();
      expect(impacts, isEmpty);
    },
  );
}
