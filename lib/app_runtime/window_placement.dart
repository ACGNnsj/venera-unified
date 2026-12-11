import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter/material.dart' show Colors, Size;
import 'package:screen_retriever/screen_retriever.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/window_placement.dart';
import 'package:venera_unified/foundation/window_placement_tracker.dart';
// ignore_for_file: deprecated_member_use
import 'package:window_manager/legacy.dart';
import 'package:window_manager/legacy.dart' as legacy_wm;

// ponytail: 0.6 legacy API seam. window_manager 0.6 dropped the MethodChannel
// the host tests mocked, so production touches the legacy singleton only
// through here and tests swap in a fake recording the same calls.
abstract interface class WindowManagerApi {
  Future<void> ensureInitialized();
  Future<void> setPreventClose(bool isPreventClose);
  Future<void> waitUntilReadyToShow([
    WindowOptions? options,
    void Function()? callback,
  ]);
  Future<void> setTitleBarStyle(
    TitleBarStyle titleBarStyle, {
    bool windowButtonVisibility = true,
  });
  Future<void> setBackgroundColor(Color backgroundColor);
  Future<void> setMinimumSize(Size size);
  Future<void> setBounds(
    Rect? bounds, {
    Offset? position,
    Size? size,
    bool animate = false,
  });
  Future<void> center({bool animate = false});
  Future<void> maximize({bool vertically = false});
  Future<void> show({bool inactive = false});
  Future<void> hide();
  Future<void> setFullScreen(bool isFullScreen);
  Future<bool> isFullScreen();
  Future<bool> isMinimized();
  Future<bool> isMaximized();
  Future<Rect> getBounds();
}

final class _LegacyWindowManager implements WindowManagerApi {
  @override
  Future<void> ensureInitialized() =>
      legacy_wm.windowManager.ensureInitialized();
  @override
  Future<void> setPreventClose(bool isPreventClose) =>
      legacy_wm.windowManager.setPreventClose(isPreventClose);
  @override
  Future<void> waitUntilReadyToShow([
    WindowOptions? options,
    void Function()? callback,
  ]) => legacy_wm.windowManager.waitUntilReadyToShow(options, callback);
  @override
  Future<void> setTitleBarStyle(
    TitleBarStyle titleBarStyle, {
    bool windowButtonVisibility = true,
  }) => legacy_wm.windowManager.setTitleBarStyle(
    titleBarStyle,
    windowButtonVisibility: windowButtonVisibility,
  );
  @override
  Future<void> setBackgroundColor(Color backgroundColor) =>
      legacy_wm.windowManager.setBackgroundColor(backgroundColor);
  @override
  Future<void> setMinimumSize(Size size) =>
      legacy_wm.windowManager.setMinimumSize(size);
  @override
  Future<void> setBounds(
    Rect? bounds, {
    Offset? position,
    Size? size,
    bool animate = false,
  }) => legacy_wm.windowManager.setBounds(
    bounds,
    position: position,
    size: size,
    animate: animate,
  );
  @override
  Future<void> center({bool animate = false}) =>
      legacy_wm.windowManager.center(animate: animate);
  @override
  Future<void> maximize({bool vertically = false}) =>
      legacy_wm.windowManager.maximize(vertically: vertically);
  @override
  Future<void> show({bool inactive = false}) =>
      legacy_wm.windowManager.show(inactive: inactive);
  @override
  Future<void> hide() => legacy_wm.windowManager.hide();
  @override
  Future<void> setFullScreen(bool isFullScreen) =>
      legacy_wm.windowManager.setFullScreen(isFullScreen);
  @override
  Future<bool> isFullScreen() => legacy_wm.windowManager.isFullScreen();
  @override
  Future<bool> isMinimized() => legacy_wm.windowManager.isMinimized();
  @override
  Future<bool> isMaximized() => legacy_wm.windowManager.isMaximized();
  @override
  Future<Rect> getBounds() => legacy_wm.windowManager.getBounds();
}

/// Replaceable so host tests can record window calls without a channel.
WindowManagerApi windowManager = _LegacyWindowManager();
Rect _visibleArea(Display display) {
  final position = display.visiblePosition;
  final size = display.visibleSize ?? display.size;
  return Rect.fromLTWH(
    position?.dx ?? 0,
    position?.dy ?? 0,
    size.width,
    size.height,
  );
}

Future<bool> _validatePlacement(Rect rect) async {
  try {
    final displays = await screenRetriever.getAllDisplays();
    return WindowPlacement.overlapsDisplays(rect, displays.map(_visibleArea));
  } on Object {
    // Display availability is unverifiable; fail closed so restoration resets.
    return false;
  }
}

Future<Rect> _resetToPrimary() async {
  Rect? visibleArea;
  try {
    visibleArea = _visibleArea(await screenRetriever.getPrimaryDisplay());
  } on Object {
    // Use the legacy centered default when the primary display is unavailable.
  }
  var rect = WindowPlacement.defaultPlacement.rect;
  if (visibleArea != null) {
    final width = rect.width.clamp(0.0, visibleArea.width).toDouble();
    final height = rect.height.clamp(0.0, visibleArea.height).toDouble();
    rect = Rect.fromCenter(
      center: visibleArea.center,
      width: width,
      height: height,
    );
    await windowManager.setMinimumSize(
      Size(
        500.0.clamp(0.0, visibleArea.width),
        600.0.clamp(0.0, visibleArea.height),
      ),
    );
  }
  await windowManager.setBounds(rect);
  if (visibleArea == null) await windowManager.center();
  return rect;
}

/// Failed core startup never reaches normal placement initialization. Reveal a
/// closable diagnostic window without opening the failed data directory again.
Future<void> showStartupFailureWindow() async {
  await windowManager.ensureInitialized();
  await windowManager.setPreventClose(false);
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      title: 'Venera Unified',
      titleBarStyle: TitleBarStyle.normal,
      minimumSize: Size(500, 600),
    ),
  );
  await windowManager.setBounds(WindowPlacement.defaultPlacement.rect);
  await windowManager.show();
}

/// One native window owns initialization and the handoff between widget mounts.
class WindowPlacementHost {
  WindowPlacementHost({
    required Future<void> Function() initialize,
    required Future<WindowPlacement?> Function() read,
    required Future<void> Function(WindowPlacement placement) save,
    Future<bool> Function(Rect rect)? validate,
    this.onError = _logError,
  }) : _read = read,
       _save = save,
       _validate = validate,
       _initializeWindow = initialize {
    // Initialization can fail before a widget has attached. Keep the original
    // failure for initialize()/trackers without creating an unobserved Future.
    unawaited(_ready.future.then<void>((_) {}, onError: (Object _) {}));
  }

  factory WindowPlacementHost.platform({
    required String dataPath,
    required bool linux,
    required bool macos,
    void Function(Object error, StackTrace stack) onError = _logError,
  }) {
    // Capture the host's destination; a later global path change cannot redirect
    // an already accepted write to another window's data directory.
    final file = File('$dataPath/window_placement');
    late final WindowPlacementHost host;
    host = WindowPlacementHost(
      initialize: () async {
        await windowManager.ensureInitialized();
        await windowManager.setPreventClose(true);
        // The plugin's optional callback is void; await our whole restore chain
        // outside it, once per native host rather than once per widget mount.
        await windowManager.waitUntilReadyToShow();
        await windowManager.setTitleBarStyle(
          TitleBarStyle.hidden,
          windowButtonVisibility: macos,
        );
        if (linux) await windowManager.setBackgroundColor(Colors.transparent);
        await windowManager.setMinimumSize(const Size(500, 600));
        WindowPlacement placement;
        try {
          placement = WindowPlacement.fromJson(
            jsonDecode(await file.readAsString()),
          );
        } catch (_) {
          placement = WindowPlacement.defaultPlacement;
        }
        Future<void> apply() async {
          if (await _validatePlacement(placement.rect)) {
            await windowManager.setBounds(placement.rect);
          } else {
            host._lastValidRect = await _resetToPrimary();
          }
          if (placement.isMaximized) await windowManager.maximize();
        }

        if (linux) {
          await windowManager.show();
          await apply();
        } else {
          await apply();
          await windowManager.show();
        }
      },
      read: () async {
        // A minimized Windows window reports isMaximized=false and may return
        // sentinel bounds. Preserve its last visible placement instead.
        if (await windowManager.isMinimized()) return null;
        final bounds = await windowManager.getBounds();
        final maximized = await windowManager.isMaximized();
        if (await windowManager.isMinimized()) return null;
        return WindowPlacement(bounds, maximized);
      },
      save: (placement) async {
        // A synchronous write cannot interleave with a reader on this
        // isolate, so no snapshot can observe the truncated window between
        // create and write and mistake it for an empty placement.
        file.writeAsStringSync(jsonEncode(placement.toJson()));
      },
      validate: _validatePlacement,
      onError: onError,
    );
    return host;
  }

  final Future<void> Function() _initializeWindow;
  final Future<WindowPlacement?> Function() _read;
  final Future<void> Function(WindowPlacement placement) _save;
  final Future<bool> Function(Rect rect)? _validate;
  final void Function(Object error, StackTrace stack) onError;
  final _ready = Completer<void>();
  Future<void>? _initialization;
  Future<void> _handoff = Future.value();
  WindowPlacementTracker? _current;
  Rect? _lastValidRect;
  ({Object error, StackTrace stack})? _writeFailure;

  static void _logError(Object error, StackTrace stack) =>
      Log.error('Window placement', error, stack);

  void _reportError(Object error, StackTrace stack) {
    try {
      onError(error, stack);
    } catch (reportError, reportStack) {
      Zone.current.handleUncaughtError(reportError, reportStack);
    }
  }

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    try {
      await _initializeWindow();
      _ready.complete();
    } catch (error, stack) {
      _ready.completeError(error, stack);
      rethrow;
    }
  }

  Future<WindowPlacement?> _readSnapshot() async {
    final current = await _read();
    if (current == null) {
      final failure = _writeFailure;
      if (failure != null) {
        // A failed overwrite may have truncated the file. A new mount that
        // cannot sample while minimized must not acknowledge the old write.
        Error.throwWithStackTrace(failure.error, failure.stack);
      }
      return null;
    }
    final isValid = _validate == null
        ? WindowPlacement.validate(current.rect)
        : await _validate(current.rect);
    if (isValid) _lastValidRect = current.rect;
    // This fallback belongs to the native window, not one widget mount. A
    // maximized window can report negative borders across a remount. Handoff
    // serializes reads so even the old mount's late valid bounds are retained.
    return WindowPlacement(
      _lastValidRect ?? WindowPlacement.defaultPlacement.rect,
      current.isMaximized,
    );
  }

  Future<void> _saveSnapshot(WindowPlacement placement) async {
    try {
      await _save(placement);
      _writeFailure = null;
    } catch (error, stack) {
      _writeFailure = (error: error, stack: stack);
      rethrow;
    }
  }

  WindowPlacementTracker attach() {
    final previous = _current;
    if (previous != null) {
      // Stop immediately, even while waiting for an earlier mount's drain.
      final disposed = previous.dispose();
      _handoff = Future.wait<void>([
        _handoff,
        disposed.then<void>((_) {}, onError: _reportError),
      ]);
    }
    // Keep the entire predecessor chain. An intermediate tracker disposed while
    // waiting for ready must not let a third mount bypass the oldest writer.
    final ready = Future.wait<void>([_ready.future, _handoff]);
    final tracker = WindowPlacementTracker(
      ready: ready,
      read: _readSnapshot,
      save: _saveSnapshot,
      onError: _reportError,
    );
    _current = tracker;
    return tracker;
  }
}
