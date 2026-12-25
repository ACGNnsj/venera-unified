// ignore_for_file: deprecated_member_use

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera_unified/components/window_frame.dart';

import 'package:venera_unified/features/reader/volume.dart';
import 'package:venera_unified/features/reader/volume_controller.dart';
import 'package:venera_unified/features/reader/window_controller.dart';
import 'package:venera_unified/features/reader/platform_effects.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/window_manager_seam.dart'
    as wm_seam
    show windowManager;
import 'reader_page_types.dart';
import 'reader_page_state.dart';
import 'reader_page_state_helpers.dart';
import 'reader_page_contract.dart';

mixin ReaderPageEnvironment<S extends ReaderStateHost>
    on
        ReaderStateFields<S>,
        ReaderStateHelpers<S>,
        WidgetsBindingObserver,
        ReaderStateContract<S> {
  // window_manager addresses one native window per engine. Keep its serial
  // coordinator across route and WindowFrame replacements, with scoped owners.
  final _nativeWindowCoordinator = ReaderWindowCoordinator(
    hide: wm_seam.windowManager.hide,
    show: wm_seam.windowManager.show,
    setFullscreen: wm_seam.windowManager.setFullScreen,
  );

  @override
  void setImageCacheSize() => unawaited(readerImageCachePolicy.configure());

  @override
  bool get supportsVolumeKeys => App.isAndroid;

  @override
  ReaderVolumeConnection createVolumeConnection(
    void Function(Object?) onEvent,
  ) => connectReaderVolume(onEvent);

  @override
  void handleVolumeEvent() {
    readerVolumeRequested = true;
    readerObserveVolume(readerUpdateVolume());
  }

  @override
  void stopVolumeEvent() {
    readerVolumeRequested = false;
    readerObserveVolume(readerUpdateVolume());
  }

  @override
  ReaderOrientation get readerOrientation =>
      readerPlatformEffects?.handle.orientation ?? ReaderOrientation.system;

  @override
  void cycleReaderOrientation() {
    if (readerSessionFrozen) return;
    if (readerPlatformEffects?.cycleOrientation() == true) setState(() {});
  }

  @override
  void updateSystemUi(bool menuOpen) {
    if (readerSessionFrozen) return;
    readerPlatformEffects?.setSystemBarsVisible(
      menuOpen || preferences.showSystemStatusBar,
    );
  }

  @override
  Future<void> requestExit() => readerSessionFrozen
      ? Future.value()
      : readerExitGuardKey.currentState?.requestExit() ?? Future.value();

  @override
  void initReaderWindow() {
    if (!App.isDesktop || readerWindowController != null) return;
    final frame = readerExitFrame;
    if (frame == null || frame.isClosing) return;
    final navigator = Navigator.of(context, rootNavigator: true);
    readerWindowController = ReaderWindowController(
      coordinator: windowCoordinator,
      frameIdentity: frame.setWindowFrame,
      initialFrameVisible: !frame.isWindowFrameHidden,
      setFrameVisible: frame.setWindowFrame,
      addCloseListener: frame.addCloseListener,
      removeCloseListener: frame.removeCloseListener,
      canPop: navigator.canPop,
      pop: () {
        if (readerSessionFrozen) return;
        if (ModalRoute.of(context)?.isCurrent == true) {
          unawaited(requestExit());
        } else {
          unawaited(navigator.maybePop());
        }
      },
      onError: (error, stack) =>
          Log.error('Reader', 'Window transition failed: $error', stack),
    );
    readerReleaseWindowHost = readerSessionRegistry?.retain(
      cancel: disposeReaderWindow,
      close: readerCloseReaderWindow,
    );
    frame.addCloseStartListener(readerHoldWindowEffects);
    frame.addCloseFailureListener(readerResumeWindowEffects);
    frame.addExitTask(readerPrepareWindowEffects);
    if (frame.isClosing) readerHoldWindowEffects();
    readerObserveWindow(readerWindowController!.attach());
    // Best-effort snapshot: set(true) is a frame-only sync when the native
    // state already matches, so this never flashes the window itself.
    wm_seam.windowManager.isFullScreen().then((fullscreen) {
      readerFullscreenBeforeReading ??= fullscreen;
      if (fullscreen) unawaited(WindowFullscreen.set(true));
    }, onError: (_) {});
  }

  @override
  ReaderWindowCoordinator get windowCoordinator => _nativeWindowCoordinator;

  @override
  void fullscreen() {
    if (readerSessionFrozen) return;
    final window = readerWindowController;
    if (window != null) readerObserveWindow(window.toggle());
  }

  @override
  void disposeReaderWindow() => readerObserveWindow(readerCloseReaderWindow());
}
