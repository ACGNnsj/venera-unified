import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/reader/gesture.dart';
import 'package:venera_unified/features/reader/gesture_port.dart';
import 'package:venera_unified/features/reader/gesture_request.dart';
import 'package:venera_unified/features/reader/reader_viewport.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/foundation/reader_settings.dart';
import 'package:venera_unified/foundation/tap_grid.dart';

class _Viewport implements ReaderImageViewController {
  bool consumeTap = false;
  @override
  bool handleOnTap(Offset point) => consumeTap;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Harness {
  final work = ImageWork();
  final changes = ValueNotifier(0);
  final calls = <String>[];
  final viewport = _Viewport();
  final identity = Object();
  var menuOpen = false;
  var menuLocked = false;
  var onCommentsPage = false;
  var enableTapToTurnPages = false;
  String tapZoneGrid = '';

  ReaderGestureRequest createRequest() => ReaderGestureRequest(
    identity: identity,
    isCurrent: () => true,
    viewport: viewport,
    preferences: ReaderSettings.resolve(
      global: {
        'enableDoubleTapToZoom': false,
        'enableTapToTurnPages': enableTapToTurnPages,
        'reverseTapToTurnPages': false,
        'tapZoneGrid': tapZoneGrid,
      },
    ),
    vertical: false,
    reversed: false,
    onCommentsPage: onCommentsPage,
    canUseImage: true,
    turnPage: (forward) => calls.add(forward ? 'next' : 'prev'),
    turnWheel: (_) {},
    toggleAutomaticReading: () {},
    stopAutomaticReading: () {},
    acquirePause: () => () {},
    fullscreen: () {},
    exit: () async {},
  );

  Widget build() => MaterialApp(
    home: Scaffold(
      body: SizedBox(
        width: 300,
        height: 600,
        child: ReaderGestureDetector(
          imageWork: work,
          changes: changes,
          createRequest: createRequest,
          onPortChanged: (ReaderGesturePort _, bool _) {},
          isMenuOpen: () => menuOpen,
          isMenuLocked: () => menuLocked,
          toggleMenu: () {
            menuOpen = !menuOpen;
            calls.add(menuOpen ? 'menu-open' : 'menu-close');
          },
          openSettings: () {},
          openChapters: () {},
          child: const SizedBox.expand(),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('enabled tap grid dispatches prev, next, toolbar, and none', (
    tester,
  ) async {
    final harness = _Harness()
      ..tapZoneGrid = 'on:prev,none,next,prev,toolbar,next,prev,none,next';
    await tester.pumpWidget(harness.build());

    // Cell 0 (top-left): prev — even though enableTapToTurnPages is false.
    await tester.tapAt(const Offset(50, 100));
    await tester.pump();
    // Cell 1 (top-center): none — must not open menu or turn page.
    await tester.tapAt(const Offset(150, 100));
    await tester.pump();
    // Cell 2 (top-right): next.
    await tester.tapAt(const Offset(250, 100));
    await tester.pump();
    // Cell 4 (center): toolbar.
    await tester.tapAt(const Offset(150, 300));
    await tester.pump();

    expect(harness.calls, ['prev', 'next', 'menu-open']);
  });

  testWidgets('open menu is dismissed by active cell, ignored by none cell', (
    tester,
  ) async {
    final harness = _Harness()
      ..menuOpen = true
      ..tapZoneGrid = TapGridProfile.antiAccidental().encode();
    await tester.pumpWidget(harness.build());

    // Outer cell is none: does not close open menu.
    await tester.tapAt(const Offset(50, 100));
    await tester.pump();
    expect(harness.menuOpen, isTrue);
    expect(harness.calls, isEmpty);

    // Center toolbar cell closes open menu.
    await tester.tapAt(const Offset(150, 300));
    await tester.pump();
    expect(harness.menuOpen, isFalse);
    expect(harness.calls, ['menu-close']);
  });

  testWidgets('toolbar respects menu lock and comments page blocks all cells', (
    tester,
  ) async {
    final harness = _Harness()
      ..menuLocked = true
      ..tapZoneGrid = 'on:prev,none,next,prev,toolbar,next,prev,none,next';
    await tester.pumpWidget(harness.build());

    await tester.tapAt(const Offset(150, 300));
    await tester.pump();
    expect(harness.calls, isEmpty);

    harness
      ..menuLocked = false
      ..onCommentsPage = true;
    // Toolbar, prev, and next must all be blocked on the comments page.
    await tester.tapAt(const Offset(150, 300));
    await tester.pump();
    await tester.tapAt(const Offset(50, 100));
    await tester.pump();
    await tester.tapAt(const Offset(250, 100));
    await tester.pump();
    expect(harness.calls, isEmpty);
  });

  testWidgets('disabled tap grid falls back to legacy tap-to-turn behavior', (
    tester,
  ) async {
    final harness = _Harness()
      ..enableTapToTurnPages = true
      ..tapZoneGrid = TapGridProfile.antiAccidental()
          .withEnabled(false)
          .encode();
    await tester.pumpWidget(harness.build());

    // Right edge turns page forward under legacy tap-to-turn.
    await tester.tapAt(const Offset(260, 300));
    await tester.pump();
    expect(harness.calls, ['next']);
  });
}
