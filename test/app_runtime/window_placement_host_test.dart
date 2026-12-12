// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart' show Alignment, Color;
import 'package:flutter/services.dart';
import 'package:window_manager/legacy.dart' as legacy_wm;
import 'package:flutter_test/flutter_test.dart';
// window_manager already owns this display API; keep the manifest unchanged.
// ignore: depend_on_referenced_packages
import 'package:screen_retriever/screen_retriever.dart';
import 'package:venera_unified/app_runtime/window_placement.dart';
import 'package:venera_unified/foundation/window_manager_seam.dart';
import 'package:venera_unified/foundation/window_placement.dart';
import 'package:venera_unified/foundation/window_placement_tracker.dart';
import 'support/manual_timer.dart';

const _first = WindowPlacement(Rect.fromLTWH(20, 30, 901, 602), false);
const _latest = WindowPlacement(Rect.fromLTWH(40, 50, 1100, 750), true);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final originalScreens = ScreenRetrieverPlatform.instance;
    const primary = Display(
      id: 'primary',
      name: 'Primary',
      size: Size(1920, 1080),
      visiblePosition: Offset.zero,
      visibleSize: Size(1920, 1040),
      scaleFactor: 1,
    );
    ScreenRetrieverPlatform.instance = _TestScreens(const [primary], primary);
    addTearDown(() => ScreenRetrieverPlatform.instance = originalScreens);
  });

  test('startup diagnostics reveal a titled, natively closable window', () {
    return _withTimers((timers) async {
      final calls = <MethodCall>[];
      _mockWindow((call) async {
        calls.add(call);
        return switch (call.method) {
          'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
          _ => null,
        };
      });
      await showStartupFailureWindow();
      expect(
        calls.map((call) => call.method),
        containsAllInOrder([
          'ensureInitialized',
          'setPreventClose',
          'waitUntilReadyToShow',
          'setTitleBarStyle',
          'setTitle',
          'setBounds',
          'show',
        ]),
      );
      expect(
        calls.singleWhere((call) => call.method == 'setPreventClose').arguments,
        containsPair('isPreventClose', false),
      );
      expect(
        calls
            .singleWhere((call) => call.method == 'setTitleBarStyle')
            .arguments,
        allOf(
          containsPair('titleBarStyle', 'normal'),
          containsPair('windowButtonVisibility', true),
        ),
      );
      expect(
        calls.singleWhere((call) => call.method == 'setTitle').arguments,
        containsPair('title', 'Venera Unified'),
      );
      expect(
        calls.singleWhere((call) => call.method == 'setBounds').arguments,
        allOf(
          containsPair('x', 10.0),
          containsPair('y', 10.0),
          containsPair('width', 900.0),
          containsPair('height', 600.0),
        ),
      );
      expect(calls.map((call) => call.method), isNot(contains('getBounds')));
      expect(timers, isEmpty);
    });
  });

  test(
    'startup diagnostic readiness awaits the native show completion',
    () async {
      final showing = Completer<void>();
      final shown = Completer<void>();
      _mockWindow((call) async {
        if (call.method == 'show') {
          showing.complete();
          await shown.future;
        }
        return switch (call.method) {
          'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
          _ => null,
        };
      });
      var completed = false;
      final ready = showStartupFailureWindow().then((_) => completed = true);
      await showing.future;
      expect(completed, isFalse);
      shown.complete();
      await ready;
      expect(completed, isTrue);
    },
  );

  test('native diagnostic initialization failures remain observable', () async {
    final calls = <String>[];
    _mockWindow((call) async {
      calls.add(call.method);
      throw PlatformException(code: 'native-unavailable');
    });
    await expectLater(
      showStartupFailureWindow(),
      throwsA(
        isA<PlatformException>().having(
          (error) => error.code,
          'native failure',
          'native-unavailable',
        ),
      ),
    );
    expect(calls, ['ensureInitialized']);
  });

  test(
    'host shares successful initialization and never samples before ready',
    () {
      return _withTimers((timers) async {
        final initialized = Completer<void>();
        var starts = 0;
        var reads = 0;
        final saved = <WindowPlacement>[];
        final host = WindowPlacementHost(
          initialize: () {
            starts++;
            return initialized.future;
          },
          read: () async {
            reads++;
            return _first;
          },
          save: (value) async => saved.add(value),
        );
        final ready = host.initialize();
        expect(identical(ready, host.initialize()), isTrue);
        final owner = host.attach()..start();
        await pumpEventQueue();
        expect(starts, 1);
        expect(reads, 0);
        expect(saved, isEmpty);
        expect(timers, isEmpty);
        initialized.complete();
        await ready;
        await pumpEventQueue();
        expect(reads, 0);
        expect(timers, hasLength(1));
        timers.single.fire();
        await pumpEventQueue();
        expect(reads, 1);
        expect(saved, [_first]);
        await owner.dispose();
        expect(timers.single.isActive, isFalse);
      });
    },
  );

  test(
    'host caches initialization failure and makes it observable to owner',
    () {
      return _withTimers((timers) async {
        final initialized = Completer<void>();
        final failure = StateError('native initialization failed');
        final errors = <Object>[];
        var starts = 0;
        final host = WindowPlacementHost(
          initialize: () {
            starts++;
            return initialized.future;
          },
          read: () async => throw StateError('must not read before ready'),
          save: (_) async => fail('must not save before ready'),
          onError: (error, stack) => errors.add(error),
        );
        final ready = host.initialize();
        final checked = expectLater(ready, throwsA(same(failure)));
        final owner = host.attach()..start();
        initialized.completeError(failure);
        await checked;
        await pumpEventQueue();
        expect(identical(ready, host.initialize()), isTrue);
        expect(starts, 1);
        expect(timers, isEmpty);
        await expectLater(
          owner.prepareForExit(),
          throwsA(isA<WindowPlacementFailure>()),
        );
        await expectLater(
          owner.dispose(),
          throwsA(isA<WindowPlacementFailure>()),
        );
        expect(errors, contains(same(failure)));
      });
    },
  );

  test('late readiness cannot restart a disposed owner', () {
    return _withTimers((timers) async {
      final initialized = Completer<void>();
      var reads = 0;
      final host = WindowPlacementHost(
        initialize: () => initialized.future,
        read: () async {
          reads++;
          return _first;
        },
        save: (_) async => fail('disposed owner wrote placement'),
      );
      final owner = host.attach()..start();
      await owner.dispose();
      initialized.complete();
      await host.initialize();
      await pumpEventQueue();
      expect(timers, isEmpty);
      expect(reads, 0);
    });
  });

  test(
    'three owners retain the oldest slow write before latest file commit',
    () {
      return _withTimers((timers) async {
        final directory = await Directory.systemTemp.createTemp(
          'placement-owners-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final file = File('${directory.path}/window_placement');
        final writing = Completer<void>();
        final finishWrite = Completer<void>();
        var current = _first;
        var reads = 0;
        final saves = <WindowPlacement>[];
        final host = WindowPlacementHost(
          initialize: () async {},
          read: () async {
            reads++;
            return current;
          },
          save: (value) async {
            saves.add(value);
            if (saves.length == 1) {
              writing.complete();
              await finishWrite.future;
            }
            await file.writeAsString(jsonEncode(value.toJson()));
          },
        );
        await host.initialize();
        final first = host.attach()..start();
        await pumpEventQueue();
        timers.single.fire();
        await writing.future;
        final second = host.attach()..start();
        final third = host.attach()..start();
        current = _latest;
        await pumpEventQueue();
        expect(timers, hasLength(1));
        expect(reads, 1);
        expect(timers.single.isActive, isFalse);
        finishWrite.complete();
        await first.dispose();
        await second.dispose();
        await pumpEventQueue();
        expect(timers, hasLength(2));
        timers.last.fire();
        await third.prepareForExit();
        await third.dispose();
        expect(saves, [_first, _latest]);
        expect(
          WindowPlacement.fromJson(jsonDecode(await file.readAsString())),
          _latest,
        );
        expect(timers.every((timer) => !timer.isActive), isTrue);
      });
    },
  );

  test(
    'retired owner failure remains observable while replacement recovers',
    () {
      return _withTimers((timers) async {
        final failure = FileSystemException('old write failed');
        final errors = <Object>[];
        final saved = <WindowPlacement>[];
        var current = _first;
        final host = WindowPlacementHost(
          initialize: () async {},
          read: () async => current,
          save: (value) async {
            if (value == _first) throw failure;
            saved.add(value);
          },
          onError: (error, stack) => errors.add(error),
        );
        await host.initialize();
        final first = host.attach()..start();
        await pumpEventQueue();
        timers.single.fire();
        await pumpEventQueue();
        current = _latest;
        final second = host.attach()..start();
        await expectLater(
          first.dispose(),
          throwsA(
            isA<WindowPlacementFailure>().having(
              (error) => error.failures.map((entry) => entry.error),
              'write cause',
              contains(same(failure)),
            ),
          ),
        );
        await pumpEventQueue();
        expect(errors, contains(same(failure)));
        expect(timers, hasLength(2));
        final release = await second.prepareForExit();
        expect(saved, [_latest]);
        release();
        await second.dispose();
      });
    },
  );

  for (final platform in [
    (name: 'Windows', linux: false, macos: false),
    (name: 'Linux', linux: true, macos: false),
    (name: 'macOS', linux: false, macos: true),
  ]) {
    test(
      '${platform.name} restores old JSON before polling and writes real file',
      () {
        return _withTimers((timers) async {
          final directory = await Directory.systemTemp.createTemp(
            'placement-platform-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File('${directory.path}/window_placement');
          await file.writeAsString(
            '{"width":901,"height":602,"x":20,"y":30,"isMaximized":true}',
          );
          final calls = <MethodCall>[];
          _mockWindow((call) async {
            calls.add(call);
            return switch (call.method) {
              'isFullScreen' => false,
              'isMinimized' => false,
              'isMaximized' => false,
              'getBounds' => <String, double>{
                'x': 60,
                'y': 70,
                'width': 920,
                'height': 680,
              },
              _ => null,
            };
          });
          final host = WindowPlacementHost.platform(
            dataPath: directory.path,
            linux: platform.linux,
            macos: platform.macos,
          );
          final owner = host.attach()..start();
          await host.initialize();
          await pumpEventQueue();
          final methods = calls.map((call) => call.method).toList();
          expect(methods.take(3), [
            'ensureInitialized',
            'setPreventClose',
            'waitUntilReadyToShow',
          ]);
          expect(
            methods,
            containsAllInOrder(['setTitleBarStyle', 'setMinimumSize']),
          );
          expect(
            methods,
            containsAllInOrder(
              platform.linux
                  ? ['show', 'setBounds', 'maximize']
                  : ['setBounds', 'maximize', 'show'],
            ),
          );
          expect(methods.contains('setBackgroundColor'), platform.linux);
          expect(
            calls
                .singleWhere((call) => call.method == 'setTitleBarStyle')
                .arguments,
            containsPair('windowButtonVisibility', platform.macos),
          );
          expect(
            calls.singleWhere((call) => call.method == 'setBounds').arguments,
            allOf(containsPair('x', 20.0), containsPair('width', 901.0)),
          );
          expect(methods, isNot(contains('getBounds')));
          final release = await owner.prepareForExit();
          expect(
            WindowPlacement.fromJson(jsonDecode(await file.readAsString())),
            const WindowPlacement(Rect.fromLTWH(60, 70, 920, 680), false),
          );
          expect(
            calls.map((call) => call.method),
            containsAllInOrder([
              'isMinimized',
              'getBounds',
              'isMaximized',
              'isMinimized',
            ]),
          );
          release();
          await owner.dispose();
        });
      },
    );
  }

  for (final midway in [false, true]) {
    test(
      'minimized snapshot preserves saved maximized placement; midway=$midway',
      () {
        return _withTimers((timers) async {
          final directory = await Directory.systemTemp.createTemp(
            'placement-minimized-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File('${directory.path}/window_placement');
          final original = jsonEncode(_latest.toJson());
          await file.writeAsString(original);
          var sampling = false;
          var minimizedChecks = 0;
          var boundsReads = 0;
          _mockWindow((call) async {
            return switch (call.method) {
              'isFullScreen' || 'isMaximized' => false,
              'isMinimized' => sampling && (!midway || ++minimizedChecks == 2),
              'getBounds' => () {
                boundsReads++;
                return <String, double>{
                  'x': 0,
                  'y': 0,
                  'width': 700,
                  'height': 600,
                };
              }(),
              _ => null,
            };
          });
          final host = WindowPlacementHost.platform(
            dataPath: directory.path,
            linux: false,
            macos: false,
          );
          final owner = host.attach()..start();
          await host.initialize();
          await pumpEventQueue();
          sampling = true;
          final release = await owner.prepareForExit();
          expect(await file.readAsString(), original);
          expect(boundsReads, midway ? 1 : 0);
          release();
          await owner.dispose();
        });
      },
    );
  }

  for (final contents in <String?>[null, '{invalid', '{"x":"invalid"}']) {
    test(
      'missing or invalid old placement uses the established default: $contents',
      () {
        return _withTimers((timers) async {
          final directory = await Directory.systemTemp.createTemp(
            'placement-default-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File('${directory.path}/window_placement');
          if (contents != null) await file.writeAsString(contents);
          final calls = <MethodCall>[];
          _mockWindow((call) async {
            calls.add(call);
            return switch (call.method) {
              'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
              _ => null,
            };
          });
          final host = WindowPlacementHost.platform(
            dataPath: directory.path,
            linux: false,
            macos: false,
          );
          final owner = host.attach()..start();
          await host.initialize();
          final bounds = calls
              .singleWhere((call) => call.method == 'setBounds')
              .arguments;
          expect(
            bounds,
            allOf(
              containsPair('x', 10.0),
              containsPair('y', 10.0),
              containsPair('width', 900.0),
              containsPair('height', 600.0),
            ),
          );
          expect(calls.map((call) => call.method), isNot(contains('maximize')));
          await owner.dispose();
        });
      },
    );
  }

  for (final restored in [
    const Rect.fromLTWH(5000, 5000, 1280, 600),
    Rect.zero,
  ]) {
    test(
      'invalid restored bounds are never applied and center on primary: $restored',
      () {
        return _withTimers((timers) async {
          const primary = Display(
            id: 'primary',
            name: 'Primary',
            size: Size(1640, 960),
            visiblePosition: Offset(40, 60),
            visibleSize: Size(1600, 900),
            scaleFactor: 1,
          );
          final screens = _TestScreens([primary], primary);
          final originalScreens = ScreenRetrieverPlatform.instance;
          ScreenRetrieverPlatform.instance = screens;
          addTearDown(() => ScreenRetrieverPlatform.instance = originalScreens);
          final directory = await Directory.systemTemp.createTemp(
            'placement-disconnected-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File('${directory.path}/window_placement');
          await file.writeAsString(
            jsonEncode(WindowPlacement(restored, false).toJson()),
          );
          var bounds = restored;
          final calls = <MethodCall>[];
          _mockWindow((call) async {
            calls.add(call);
            return switch (call.method) {
              'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
              'getBounds' => _boundsArguments(bounds),
              'setBounds' => () {
                expect(screens.reads, greaterThan(0));
                bounds = _rectArgument(call, bounds);
              }(),
              _ => null,
            };
          });
          final host = WindowPlacementHost.platform(
            dataPath: directory.path,
            linux: false,
            macos: false,
          );
          final owner = host.attach()..start();
          await host.initialize();
          final applied = calls
              .where((call) => call.method == 'setBounds')
              .toList();
          expect(applied, hasLength(1));
          expect(
            applied.single.arguments,
            allOf(
              containsPair('x', 390.0),
              containsPair('y', 210.0),
              containsPair('width', 900.0),
              containsPair('height', 600.0),
            ),
          );
          final release = await owner.prepareForExit();
          expect(
            WindowPlacement.fromJson(jsonDecode(await file.readAsString())),
            const WindowPlacement(Rect.fromLTWH(390, 210, 900, 600), false),
          );
          release();
          await owner.dispose();
        });
      },
    );
  }

  test('offscreen samples never replace the last valid cached placement', () {
    return _withTimers((timers) async {
      const primary = Display(
        id: 'primary',
        name: 'Primary',
        size: Size(1920, 1080),
        visiblePosition: Offset.zero,
        visibleSize: Size(1920, 1040),
        scaleFactor: 1,
      );
      final screens = _TestScreens([primary], primary);
      final originalScreens = ScreenRetrieverPlatform.instance;
      ScreenRetrieverPlatform.instance = screens;
      addTearDown(() => ScreenRetrieverPlatform.instance = originalScreens);
      final directory = await Directory.systemTemp.createTemp(
        'placement-visible-cache-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/window_placement');
      const valid = WindowPlacement(Rect.fromLTWH(100, 120, 900, 600), false);
      const nextValid = WindowPlacement(
        Rect.fromLTWH(140, 160, 920, 620),
        false,
      );
      await file.writeAsString(jsonEncode(valid.toJson()));
      var bounds = valid.rect;
      _mockWindow((call) async {
        return switch (call.method) {
          'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
          'getBounds' => _boundsArguments(bounds),
          'setBounds' => () {
            bounds = _rectArgument(call, bounds);
          }(),
          _ => null,
        };
      });
      final host = WindowPlacementHost.platform(
        dataPath: directory.path,
        linux: false,
        macos: false,
      );
      final owner = host.attach()..start();
      await host.initialize();
      final release = await owner.prepareForExit();
      expect(
        WindowPlacement.fromJson(jsonDecode(await file.readAsString())).rect,
        valid.rect,
      );
      release();
      bounds = const Rect.fromLTWH(5000, 5000, 900, 600);
      timers.last.fire();
      await pumpEventQueue();
      expect(
        WindowPlacement.fromJson(jsonDecode(await file.readAsString())).rect,
        valid.rect,
      );
      bounds = nextValid.rect;
      timers.last.fire();
      await pumpEventQueue();
      expect(
        WindowPlacement.fromJson(jsonDecode(await file.readAsString())).rect,
        nextValid.rect,
      );
      await owner.dispose();
    });
  });

  for (final lookupThrows in [true, false]) {
    test(
      'unavailable displays reset restored bounds to primary (throws: $lookupThrows)',
      () {
        return _withTimers((timers) async {
          const primary = Display(
            id: 'primary',
            name: 'Primary',
            size: Size(1640, 960),
            visiblePosition: Offset(40, 60),
            visibleSize: Size(1600, 900),
            scaleFactor: 1,
          );
          final screens = _TestScreens(
            const [],
            primary,
            allDisplaysError: lookupThrows
                ? StateError('display lookup unavailable')
                : null,
          );
          final originalScreens = ScreenRetrieverPlatform.instance;
          ScreenRetrieverPlatform.instance = screens;
          addTearDown(() => ScreenRetrieverPlatform.instance = originalScreens);
          final directory = await Directory.systemTemp.createTemp(
            'placement-unavailable-restore-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File('${directory.path}/window_placement');
          const restored = WindowPlacement(
            Rect.fromLTWH(5000, 5000, 900, 600),
            false,
          );
          await file.writeAsString(jsonEncode(restored.toJson()));
          var bounds = restored.rect;
          final calls = <MethodCall>[];
          _mockWindow((call) async {
            calls.add(call);
            return switch (call.method) {
              'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
              'getBounds' => _boundsArguments(bounds),
              'setBounds' => () {
                expect(screens.reads, greaterThan(0));
                bounds = _rectArgument(call, bounds);
              }(),
              _ => null,
            };
          });
          final host = WindowPlacementHost.platform(
            dataPath: directory.path,
            linux: false,
            macos: false,
          );
          final owner = host.attach()..start();
          await host.initialize();
          final applied = calls
              .where((call) => call.method == 'setBounds')
              .toList();
          expect(applied, hasLength(1));
          expect(
            applied.single.arguments,
            allOf(
              containsPair('x', 390.0),
              containsPair('y', 210.0),
              containsPair('width', 900.0),
              containsPair('height', 600.0),
            ),
          );
          final release = await owner.prepareForExit();
          expect(
            WindowPlacement.fromJson(
              jsonDecode(await file.readAsString()),
            ).rect,
            const Rect.fromLTWH(390, 210, 900, 600),
          );
          release();
          await owner.dispose();
        });
      },
    );
  }

  for (final lookupThrows in [true, false]) {
    test(
      'unverifiable samples never replace valid cache (throws: $lookupThrows)',
      () {
        return _withTimers((timers) async {
          const primary = Display(
            id: 'primary',
            name: 'Primary',
            size: Size(1920, 1080),
            visiblePosition: Offset.zero,
            visibleSize: Size(1920, 1040),
            scaleFactor: 1,
          );
          final screens = _TestScreens(const [primary], primary);
          final originalScreens = ScreenRetrieverPlatform.instance;
          ScreenRetrieverPlatform.instance = screens;
          addTearDown(() => ScreenRetrieverPlatform.instance = originalScreens);
          final directory = await Directory.systemTemp.createTemp(
            'placement-unavailable-cache-',
          );
          addTearDown(() => directory.delete(recursive: true));
          final file = File('${directory.path}/window_placement');
          const valid = WindowPlacement(
            Rect.fromLTWH(100, 120, 900, 600),
            false,
          );
          await file.writeAsString(jsonEncode(valid.toJson()));
          var bounds = valid.rect;
          _mockWindow((call) async {
            return switch (call.method) {
              'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
              'getBounds' => _boundsArguments(bounds),
              'setBounds' => () {
                bounds = _rectArgument(call, bounds);
              }(),
              _ => null,
            };
          });
          final host = WindowPlacementHost.platform(
            dataPath: directory.path,
            linux: false,
            macos: false,
          );
          final owner = host.attach()..start();
          await host.initialize();
          final release = await owner.prepareForExit();
          expect(
            WindowPlacement.fromJson(
              jsonDecode(await file.readAsString()),
            ).rect,
            valid.rect,
          );
          release();
          ScreenRetrieverPlatform.instance = _TestScreens(
            const [],
            primary,
            allDisplaysError: lookupThrows
                ? StateError('display lookup unavailable')
                : null,
          );
          bounds = const Rect.fromLTWH(5000, 5000, 900, 600);
          timers.last.fire();
          await pumpEventQueue();
          expect(
            WindowPlacement.fromJson(
              jsonDecode(await file.readAsString()),
            ).rect,
            valid.rect,
          );
          await owner.dispose();
        });
      },
    );
  }
  test('platform readiness includes awaited native show completion', () {
    return _withTimers((timers) async {
      final directory = await Directory.systemTemp.createTemp(
        'placement-show-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final showing = Completer<void>();
      final shown = Completer<void>();
      var reads = 0;
      _mockWindow((call) async {
        if (call.method == 'show') {
          showing.complete();
          await shown.future;
        }
        if (call.method == 'getBounds') reads++;
        return switch (call.method) {
          'isFullScreen' || 'isMaximized' || 'isMinimized' => false,
          'getBounds' => <String, double>{
            'x': 10,
            'y': 20,
            'width': 900,
            'height': 600,
          },
          _ => null,
        };
      });
      final host = WindowPlacementHost.platform(
        dataPath: directory.path,
        linux: false,
        macos: false,
      );
      final owner = host.attach()..start();
      final ready = host.initialize();
      await showing.future;
      await pumpEventQueue();
      expect(timers, isEmpty);
      expect(reads, 0);
      shown.complete();
      await ready;
      await pumpEventQueue();
      expect(timers, hasLength(1));
      await owner.prepareForExit();
      expect(reads, 1);
      await owner.dispose();
    });
  });

  test(
    'late valid snapshot survives two handoffs before invalid native bounds',
    () {
      return _withTimers((timers) async {
        final firstRead = Completer<WindowPlacement>();
        final writing = Completer<void>();
        final finishWrite = Completer<void>();
        final saved = <WindowPlacement>[];
        var reads = 0;
        final host = WindowPlacementHost(
          initialize: () async {},
          read: () {
            reads++;
            return reads == 1
                ? firstRead.future
                : Future.value(
                    const WindowPlacement(
                      Rect.fromLTWH(-32000, -32000, 120, 150),
                      true,
                    ),
                  );
          },
          save: (value) async {
            if (saved.isEmpty) {
              writing.complete();
              await finishWrite.future;
            }
            saved.add(value);
          },
        );
        await host.initialize();
        final first = host.attach()..start();
        await pumpEventQueue();
        timers.single.fire();
        final second = host.attach()..start();
        final third = host.attach()..start();
        await pumpEventQueue();
        expect(reads, 1);
        firstRead.complete(_first);
        await writing.future;
        expect(timers, hasLength(1));
        expect(reads, 1);
        finishWrite.complete();
        await first.dispose();
        await second.dispose();
        await pumpEventQueue();
        await third.prepareForExit();
        expect(saved, [_first, WindowPlacement(_first.rect, true)]);
        await third.dispose();
      });
    },
  );

  test('replacement cannot accept a partial old write while minimized', () {
    return _withTimers((timers) async {
      final directory = await Directory.systemTemp.createTemp(
        'placement-partial-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = File('${directory.path}/window_placement');
      await file.writeAsString(jsonEncode(_first.toJson()));
      final failure = FileSystemException('write interrupted', file.path);
      final reported = <Object>[];
      final written = <WindowPlacement>[];
      WindowPlacement? current = _latest;
      var failWrite = true;
      final host = WindowPlacementHost(
        initialize: () async {},
        read: () async => current,
        save: (value) async {
          written.add(value);
          if (failWrite) {
            await file.writeAsString('{"width":');
            throw failure;
          }
          await file.writeAsString(jsonEncode(value.toJson()));
        },
        onError: (error, stack) => reported.add(error),
      );
      await host.initialize();
      final first = host.attach()..start();
      await pumpEventQueue();
      timers.single.fire();
      final failed = isA<WindowPlacementFailure>().having(
        (error) => error.failures.map((item) => item.error),
        'original partial write failure',
        contains(same(failure)),
      );
      await expectLater(first.dispose(), throwsA(failed));
      expect(await file.readAsString(), '{"width":');

      current = null;
      final replacement = host.attach()..start();
      await pumpEventQueue();
      expect(reported, contains(failed));
      // Merely transferring ownership or failing to sample a minimized window
      // cannot establish that the truncated file contains a complete snapshot.
      await expectLater(replacement.prepareForExit(), throwsA(failed));
      await expectLater(replacement.prepareForExit(), throwsA(failed));
      expect(written, [_latest]);
      expect(await file.readAsString(), '{"width":');

      failWrite = false;
      current = _first;
      final release = await replacement.prepareForExit();
      expect(written, [_latest, _first]);
      expect(
        WindowPlacement.fromJson(jsonDecode(await file.readAsString())),
        _first,
      );
      release();
      current = null;
      await replacement.prepareForExit();
      expect(written, [_latest, _first]);
      await replacement.dispose();
    });
  });
}

class _TestScreens extends ScreenRetrieverPlatform {
  _TestScreens(this.displays, this.primary, {this.allDisplaysError});

  final List<Display> displays;
  final Display primary;
  final Object? allDisplaysError;
  var reads = 0;

  @override
  Future<List<Display>> getAllDisplays() async {
    reads++;
    final error = allDisplaysError;
    if (error != null) throw error;
    return displays;
  }

  @override
  Future<Display> getPrimaryDisplay() async => primary;
}

Rect _rectArgument(MethodCall call, Rect current) {
  final arguments = call.arguments as Map;
  return Rect.fromLTWH(
    (arguments['x'] as num?)?.toDouble() ?? current.left,
    (arguments['y'] as num?)?.toDouble() ?? current.top,
    (arguments['width'] as num?)?.toDouble() ?? current.width,
    (arguments['height'] as num?)?.toDouble() ?? current.height,
  );
}

Map<String, double> _boundsArguments(Rect rect) => {
  'x': rect.left,
  'y': rect.top,
  'width': rect.width,
  'height': rect.height,
};

// ponytail: 0.6 legacy has no MethodChannel to mock. The fake records the
// same MethodCall names/arguments the 0.5.x channel carried and forwards
// each call to the test handler (including the gated-show completer and
// the PlatformException failure case), so assertions stay untouched.
final class _FakeWindowManager implements WindowManagerApi {
  _FakeWindowManager(this.handler);

  final Future<Object?> Function(MethodCall) handler;

  Future<Object?> _invoke(String method, [Map<String, Object?>? arguments]) =>
      handler(MethodCall(method, arguments));

  @override
  Future<void> ensureInitialized() async {
    await _invoke('ensureInitialized');
  }

  @override
  Future<void> hide() async {
    await _invoke('hide');
  }

  @override
  Future<void> setPreventClose(bool isPreventClose) async {
    await _invoke('setPreventClose', {'isPreventClose': isPreventClose});
  }

  @override
  Future<void> waitUntilReadyToShow([
    legacy_wm.WindowOptions? options,
    void Function()? callback,
  ]) async {
    await _invoke('waitUntilReadyToShow');
    if (options?.titleBarStyle != null) {
      await setTitleBarStyle(
        options!.titleBarStyle!,
        windowButtonVisibility: options.windowButtonVisibility ?? true,
      );
    }
    if (await isFullScreen()) await setFullScreen(false);
    if (await isMaximized()) await unmaximize();
    if (await isMinimized()) await restore();
    if (options?.size != null) await setSize(options!.size!);
    if (options?.center == true) await setAlignment(Alignment.center);
    if (options?.minimumSize != null) {
      await setMinimumSize(options!.minimumSize!);
    }
    if (options?.maximumSize != null) {
      await setMaximumSize(options!.maximumSize!);
    }
    if (options?.alwaysOnTop != null) {
      await setAlwaysOnTop(options!.alwaysOnTop!);
    }
    if (options?.fullScreen != null) await setFullScreen(options!.fullScreen!);
    if (options?.backgroundColor != null) {
      await setBackgroundColor(options!.backgroundColor!);
    }
    if (options?.skipTaskbar != null) {
      await setSkipTaskbar(options!.skipTaskbar!);
    }
    if (options?.title != null) await setTitle(options!.title!);
    callback?.call();
  }

  @override
  Future<void> setTitleBarStyle(
    legacy_wm.TitleBarStyle titleBarStyle, {
    bool windowButtonVisibility = true,
  }) async {
    await _invoke('setTitleBarStyle', {
      'titleBarStyle': titleBarStyle.name,
      'windowButtonVisibility': windowButtonVisibility,
    });
  }

  Future<void> setTitle(String title) async {
    await _invoke('setTitle', {'title': title});
  }

  Future<void> setSize(Size size, {bool animate = false}) async {
    await _invoke('setSize', {'width': size.width, 'height': size.height});
  }

  Future<void> setAlignment(Alignment alignment, {bool animate = false}) async {
    await _invoke('setAlignment');
  }

  Future<void> setMaximumSize(Size size) async {
    await _invoke('setMaximumSize', {
      'width': size.width,
      'height': size.height,
    });
  }

  Future<void> setAlwaysOnTop(bool alwaysOnTop) async {
    await _invoke('setAlwaysOnTop', {'alwaysOnTop': alwaysOnTop});
  }

  Future<void> setSkipTaskbar(bool skipTaskbar) async {
    await _invoke('setSkipTaskbar', {'skipTaskbar': skipTaskbar});
  }

  @override
  Future<bool> isFullScreen() async =>
      await _invoke('isFullScreen') as bool? ?? false;

  @override
  Future<void> setFullScreen(bool isFullScreen) async {
    await _invoke('setFullScreen', {'isFullScreen': isFullScreen});
  }

  Future<void> unmaximize() async {
    await _invoke('unmaximize');
  }

  Future<void> restore() async {
    await _invoke('restore');
  }

  @override
  Future<void> setBackgroundColor(Color backgroundColor) async {
    await _invoke('setBackgroundColor');
  }

  @override
  Future<void> setMinimumSize(Size size) async {
    await _invoke('setMinimumSize', {
      'width': size.width,
      'height': size.height,
    });
  }

  @override
  Future<void> setBounds(
    Rect? bounds, {
    Offset? position,
    Size? size,
    bool animate = false,
  }) async {
    final arguments = <String, Object?>{'animate': animate};
    if (bounds != null) {
      arguments['x'] = bounds.left;
      arguments['y'] = bounds.top;
      arguments['width'] = bounds.width;
      arguments['height'] = bounds.height;
    } else {
      if (position != null) {
        arguments['x'] = position.dx;
        arguments['y'] = position.dy;
      }
      if (size != null) {
        arguments['width'] = size.width;
        arguments['height'] = size.height;
      }
    }
    await _invoke('setBounds', arguments);
  }

  @override
  Future<void> center({bool animate = false}) async {
    await _invoke('center');
  }

  @override
  Future<void> maximize({bool vertically = false}) async {
    await _invoke('maximize');
  }

  @override
  Future<void> show({bool inactive = false}) async {
    await _invoke('show', {'inactive': inactive});
  }

  @override
  Future<bool> isMinimized() async =>
      await _invoke('isMinimized') as bool? ?? false;

  @override
  Future<bool> isMaximized() async =>
      await _invoke('isMaximized') as bool? ?? false;

  @override
  Future<Rect> getBounds() async {
    final result = await _invoke('getBounds');
    if (result is Rect) return result;
    final map = result as Map;
    return Rect.fromLTWH(
      (map['x'] as num).toDouble(),
      (map['y'] as num).toDouble(),
      (map['width'] as num).toDouble(),
      (map['height'] as num).toDouble(),
    );
  }
}

void _mockWindow(Future<Object?> Function(MethodCall) handler) {
  final original = windowManager;
  windowManager = _FakeWindowManager(handler);
  addTearDown(() => windowManager = original);
}

Future<void> _withTimers(
  Future<void> Function(List<ManualPeriodicTimer>) action,
) {
  final timers = <ManualPeriodicTimer>[];
  return runZoned(
    () => action(timers),
    zoneSpecification: ZoneSpecification(
      createPeriodicTimer: (self, parent, zone, duration, callback) {
        expect(duration, const Duration(milliseconds: 100));
        final timer = ManualPeriodicTimer(callback);
        timers.add(timer);
        return timer;
      },
    ),
  );
}
