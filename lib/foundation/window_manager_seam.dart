import 'dart:async';
import 'dart:ui' show Color, Offset, Rect;

import 'package:flutter/material.dart' show Size;
// ignore_for_file: deprecated_member_use
import 'package:window_manager/legacy.dart';
import 'package:window_manager/legacy.dart' as legacy_wm;

// foundation 层 seam：features/components 不能 import app_runtime（结构检查禁止），接口与全局置于此层，app_runtime 仅做组合。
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
