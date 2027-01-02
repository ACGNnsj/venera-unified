// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/navigation_admission.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'package:window_manager/legacy.dart';

part 'window_frame_widgets.dart';

const _kTitleBarHeight = 36.0;

class WindowFrameController extends InheritedWidget {
  /// Reads the live host state, including when this controller was retained
  /// before close started. New owners must join an in-progress close.
  bool get isClosing => _isClosing();

  final bool Function() _isClosing;

  /// Whether the window frame is hidden.
  final bool isWindowFrameHidden;

  /// Sets the visibility of the window frame.
  final void Function(bool) setWindowFrame;

  /// Adds a listener that will be called when close button is clicked.
  /// The listener should return `true` to allow the window to be closed.
  final void Function(WindowCloseListener listener) addCloseListener;

  /// Removes a close listener.
  final void Function(WindowCloseListener listener) removeCloseListener;

  /// Synchronously freezes owners after guards accept close, before any waits.
  final void Function(VoidCallback listener) addCloseStartListener,
      removeCloseStartListener;

  /// Final shutdown tasks run in reverse registration order after close guards.
  final void Function(Future<void> Function() task) addExitTask, removeExitTask;

  final void Function(Future<void> task) trackExitTask;

  final void Function(VoidCallback listener) addCloseFailureListener,
      removeCloseFailureListener;

  final VoidCallback forceExit;

  const WindowFrameController._create({
    required bool Function() isClosing,
    required this.isWindowFrameHidden,
    required this.setWindowFrame,
    required this.addCloseListener,
    required this.removeCloseListener,
    required this.addCloseStartListener,
    required this.removeCloseStartListener,
    required this.addExitTask,
    required this.removeExitTask,
    required this.trackExitTask,
    required this.addCloseFailureListener,
    required this.removeCloseFailureListener,
    required this.forceExit,
    required super.child,
  }) : _isClosing = isClosing;

  @override
  bool updateShouldNotify(covariant InheritedWidget oldWidget) {
    return false;
  }
}

class WindowFrame extends StatefulWidget {
  const WindowFrame(
    this.child, {
    this.debugAction,
    this.onExit,
    this.finalize,
    this.isFinalizing,
    this.readClosingStage,
    this.subscribeClosingStage,
    super.key,
  });

  final Widget child;

  final VoidCallback? debugAction;

  final VoidCallback? onExit;

  /// Runs only after every reversible preparation and its writes settle.
  final WindowFinalizer? finalize;

  /// A remounted window must preserve its host's irreversible close state.
  final bool Function()? isFinalizing;

  /// Optional live shutdown stage label shown in the closing dialog.
  final String? Function()? readClosingStage;

  /// Subscribes to shutdown stage updates; returns an unsubscribe callback.
  final VoidCallback Function(void Function(String?) listener)?
  subscribeClosingStage;

  @override
  State<WindowFrame> createState() => _WindowFrameState();

  static WindowFrameController of(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<WindowFrameController>()!;
  }
}

typedef WindowCloseListener = bool Function();

typedef WindowFinalizer = Future<void> Function(Future<void> Function() drain);

/// App-scope fullscreen executor (the fullscreen keyboard shortcut and the
/// reader's fullscreen snapshot restore). Requests run one at a time so a
/// quick double toggle can't interleave the hide / switch / show steps.
///
/// This bypasses the reader's ownership coordinator on purpose: it only runs
/// while no reader owner is attached (in-reader toggles keep using the
/// controller). The frame hook below is the only frame coupling: a visibility
/// read/write pair installed by [_WindowFrameState], so the context-less
/// executor can still hide the app-drawn title bar.
abstract final class WindowFullscreen {
  static Future<void> _queue = Future.value();

  static void Function(bool)? _setFrameVisible;

  /// Installs (or, with null, clears) the frame visibility hook.
  static void installFrameHook({void Function(bool)? setVisible}) {
    _setFrameVisible = setVisible;
  }

  static Future<void> toggle() => _enqueue(() async {
    await _apply(!await windowManager.isFullScreen());
  });

  static Future<void> set(bool fullscreen) =>
      _enqueue(() => _apply(fullscreen));

  static Future<void> _enqueue(Future<void> Function() task) {
    if (!App.isDesktop) return Future.value();
    return _queue = _queue.then((_) => task()).catchError((Object e) {
      Log.error('Window', 'Failed to switch fullscreen: $e');
    });
  }

  static Future<void> _apply(bool fullscreen) async {
    if (await windowManager.isFullScreen() != fullscreen) {
      await windowManager.hide();
      await windowManager.setFullScreen(fullscreen);
      await windowManager.show();
    }
    // The title bar is drawn by the app; fullscreen hides it.
    _setFrameVisible?.call(!fullscreen);
  }
}

class _WindowFrameState extends State<WindowFrame> with WindowListener {
  bool isWindowFrameHidden = false;

  bool useDarkTheme = false;

  var closeListeners = <WindowCloseListener>[];

  final _exitTasks = <Future<void> Function()>[];

  final _pendingExitTasks = <Future<void>>{};

  final _closeStartListeners = <VoidCallback>[];

  final _closeFailureListeners = <VoidCallback>[];

  final _activePointers = <int>{};

  final _contentFocus = FocusScopeNode(debugLabel: 'window content');

  final _shutdownFocus = FocusScopeNode(
    debugLabel: 'window shutdown',
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );

  FocusNode? _previousFocus;

  bool _closing = false;

  bool _exited = false;

  bool _finalizing = false;

  bool _finalizationRunning = false;

  bool _finalizationFailed = false;
  String? _closingStage;
  VoidCallback? _unsubscribeClosingStage;

  WindowFinalizer? _finalize;

  @override
  void initState() {
    super.initState();
    if (App.isDesktop) windowManager.addListener(this);
    _bindClosingStage();
    WindowFullscreen.installFrameHook(setVisible: setWindowFrame);
    if (widget.isFinalizing?.call() == true) {
      _finalizing = true;
      _closing = true;
      _contentFocus.descendantsAreFocusable = false;
      _finalize = widget.finalize;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_finishFinalClose());
      });
    }
  }

  @override
  void onWindowClose() => _onClose();

  void _bindClosingStage() {
    _unsubscribeClosingStage?.call();
    _closingStage = widget.readClosingStage?.call();
    _unsubscribeClosingStage = widget.subscribeClosingStage?.call((stage) {
      if (!mounted || _closingStage == stage) return;
      setState(() => _closingStage = stage);
    });
  }

  @override
  void didUpdateWidget(covariant WindowFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subscribeClosingStage != widget.subscribeClosingStage ||
        oldWidget.readClosingStage != widget.readClosingStage) {
      _bindClosingStage();
    }
  }

  @override
  void dispose() {
    WindowFullscreen.installFrameHook();
    _unsubscribeClosingStage?.call();
    _unsubscribeClosingStage = null;
    if (App.isDesktop) windowManager.removeListener(this);
    _contentFocus.dispose();
    _shutdownFocus.dispose();
    super.dispose();
  }

  /// Sets the visibility of the window frame.
  void setWindowFrame(bool show) {
    // A native transition can finish after this Flutter frame was replaced.
    // Its native owner still drains; the retired frame has nothing to render.
    if (!mounted || isWindowFrameHidden == !show) return;
    setState(() {
      isWindowFrameHidden = !show;
    });
  }

  /// Adds a listener that will be called when close button is clicked.
  /// The listener should return `true` to allow the window to be closed.
  void addCloseListener(WindowCloseListener listener) {
    closeListeners.add(listener);
  }

  /// Removes a close listener.
  void removeCloseListener(WindowCloseListener listener) {
    closeListeners.remove(listener);
  }

  void _forceExit() {
    if (!mounted || _exited) return;
    setState(() => _exited = true);
    (widget.onExit ?? () => exit(0))();
  }

  void _trackExitTask(Future<void> task) {
    late final Future<void> pending;
    pending = task.then<void>(
      (_) {
        _pendingExitTasks.remove(pending);
      },
      onError: (Object error, StackTrace stack) {
        // Keep a failed write visible to the next drain during shutdown. It
        // may fail while another owner's callback is still being awaited.
        if (!_closing) _pendingExitTasks.remove(pending);
        Error.throwWithStackTrace(error, stack);
      },
    );
    _pendingExitTasks.add(pending);
    // Report failures even if no close attempt is currently waiting.
    unawaited(
      pending.catchError((Object error, StackTrace stack) {
        if (!_closing) _reportExitError(error, stack);
      }),
    );
  }

  void _addExitTask(Future<void> Function() task) {
    if (_finalizing) {
      _trackExitTask(Future<void>.sync(task));
    } else {
      _exitTasks.add(task);
    }
  }

  void _reportExitError(Object error, StackTrace stack) {
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stack,
        library: 'window shutdown',
      ),
    );
  }

  void _onClose() async {
    if (_exited) return;
    if (_finalizing) {
      await _finishFinalClose();
      return;
    }
    if (_closing || _exited) return;
    for (var listener in List.of(closeListeners)) {
      if (!closeListeners.contains(listener)) continue;
      if (!listener()) {
        return;
      }
    }
    _previousFocus = FocusManager.instance.primaryFocus;
    _contentFocus.descendantsAreFocusable = false;
    setState(() => _closing = true);
    for (final pointer in _activePointers.toList()) {
      GestureBinding.instance.cancelPointer(pointer);
    }
    try {
      final startFailures = <({Object error, StackTrace stack})>[];
      for (final listener in _closeStartListeners.toList()) {
        if (!_closeStartListeners.contains(listener)) continue;
        try {
          listener();
        } catch (error, stack) {
          // Keep freezing the remaining owners even if one cannot prepare.
          // Recovery waits until all accepted work is drained below.
          startFailures.add((error: error, stack: stack));
        }
      }
      if (startFailures.isNotEmpty) {
        for (final failure in startFailures.skip(1)) {
          _reportExitError(failure.error, failure.stack);
        }
        final failure = startFailures.first;
        Error.throwWithStackTrace(failure.error, failure.stack);
      }
      // A disposed reader may already have detached its callback but still be
      // saving. Drain it before application-level sync inspects pending uploads.
      await _drainPendingExitTasks();
      final prepared = <Future<void> Function()>{};
      while (_exitTasks.any((task) => !prepared.contains(task))) {
        for (final task in _exitTasks.reversed.toList()) {
          if (!mounted || _exited) return;
          if (_exitTasks.contains(task) && prepared.add(task)) await task();
          // A callback may dispose or mount an owner while awaiting its writes.
          // Join new tasks as well before entering irreversible finalization.
          await _drainPendingExitTasks();
        }
      }
      if (!mounted || _exited) return;
      if (widget.finalize != null) {
        _finalizing = true;
        _finalize = widget.finalize;
        await _finishFinalClose();
      } else {
        _forceExit();
      }
    } catch (error, stack) {
      if (_finalizing) {
        if (mounted && !_exited) setState(() => _finalizationFailed = true);
        _reportExitError(error, stack);
        return;
      }
      // A callback can fail after registering writes. Keep admission closed
      // until those writes have settled before releasing other services.
      try {
        await _drainPendingExitTasks();
      } catch (drainError, drainStack) {
        if (!identical(drainError, error)) {
          _reportExitError(drainError, drainStack);
        }
      }
      for (final listener in _closeFailureListeners.reversed.toList()) {
        if (!_closeFailureListeners.contains(listener)) continue;
        try {
          listener();
        } catch (releaseError, releaseStack) {
          _reportExitError(releaseError, releaseStack);
        }
      }
      _reportExitError(error, stack);
      if (mounted && !_exited) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text('Unable to close. Please try again.'.tl),
            action: SnackBarAction(label: 'Retry'.tl, onPressed: _onClose),
          ),
        );
      }
    } finally {
      if (!_finalizing) {
        if (mounted) {
          setState(() => _closing = false);
          if (!_exited) {
            _contentFocus.descendantsAreFocusable = true;
            final previous = _previousFocus;
            if (previous?.context != null && previous!.canRequestFocus) {
              previous.requestFocus();
            }
          }
        }
        _closing = false;
        _previousFocus = null;
      }
    }
  }

  Future<void> _finishFinalClose() async {
    if (!mounted || _exited || _finalizationRunning) return;
    setState(() {
      _closing = true;
      _finalizationRunning = true;
      _finalizationFailed = false;
    });
    try {
      final finalize = _finalize;
      if (finalize == null) throw StateError('Missing application finalizer');
      await finalize(_drainPendingExitTasks);
      await _drainPendingExitTasks();
      if (mounted && !_exited) _forceExit();
    } catch (error, stack) {
      // Core resources may already be closed. Keep all admissions frozen and
      // retry the same host, never the reversible preparation callbacks.
      if (mounted && !_exited) setState(() => _finalizationFailed = true);
      _reportExitError(error, stack);
    } finally {
      _finalizationRunning = false;
    }
  }

  Future<void> _drainPendingExitTasks() async {
    final failures = <({Object error, StackTrace stack})>[];
    while (_pendingExitTasks.isNotEmpty) {
      final batch = _pendingExitTasks.toList();
      await Future.wait(
        batch.map((task) async {
          try {
            await task;
          } catch (error, stack) {
            failures.add((error: error, stack: stack));
          }
        }),
      );
      _pendingExitTasks.removeAll(batch);
    }
    if (failures.isNotEmpty) {
      for (final failure in failures.skip(1)) {
        _reportExitError(failure.error, failure.stack);
      }
      Error.throwWithStackTrace(failures.first.error, failures.first.stack);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (App.isMobile) return widget.child;

    Widget body = Stack(
      children: [
        Positioned.fill(
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(
              padding: isWindowFrameHidden
                  ? null
                  : const EdgeInsets.only(top: _kTitleBarHeight),
            ),
            child: widget.child,
          ),
        ),
        if (!isWindowFrameHidden)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              color: Colors.transparent,
              child: Theme(
                data: Theme.of(
                  context,
                ).copyWith(brightness: useDarkTheme ? Brightness.dark : null),
                child: Builder(
                  builder: (context) {
                    return SizedBox(
                      height: _kTitleBarHeight,
                      child: Row(
                        children: [
                          if (App.isMacOS)
                            DragToMoveArea(
                              child: SizedBox(
                                height: double.infinity,
                                width: 16,
                              ),
                            ).paddingRight(52)
                          else
                            const SizedBox(width: 12),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DragToMoveArea(
                              child: _WindowBrand(
                                showTitle: context.width >= changePoint2,
                                dark:
                                    useDarkTheme ||
                                    context.brightness == Brightness.dark,
                              ),
                            ),
                          ),
                          if (kDebugMode && widget.debugAction != null)
                            TextButton(
                              onPressed: widget.debugAction,
                              child: Text('Debug'),
                            ),
                          if (!App.isMacOS) _WindowButtons(onClose: _onClose),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
      ],
    );

    if (App.isLinux) {
      body = VirtualWindowFrame(child: body);
    }

    return WindowFrameController._create(
      isClosing: () => _closing || _exited,
      isWindowFrameHidden: isWindowFrameHidden,
      setWindowFrame: setWindowFrame,
      addCloseListener: addCloseListener,
      removeCloseListener: removeCloseListener,
      addCloseStartListener: _closeStartListeners.add,
      removeCloseStartListener: _closeStartListeners.remove,
      addExitTask: _addExitTask,
      removeExitTask: _exitTasks.remove,
      trackExitTask: _trackExitTask,
      addCloseFailureListener: _closeFailureListeners.add,
      removeCloseFailureListener: _closeFailureListeners.remove,
      forceExit: _forceExit,
      child: Listener(
        onPointerDown: (event) => _activePointers.add(event.pointer),
        onPointerUp: (event) => _activePointers.remove(event.pointer),
        onPointerCancel: (event) => _activePointers.remove(event.pointer),
        child: NavigationAdmission(
          allowsNavigation: () => mounted && !_closing && !_exited,
          child: Stack(
            children: [
              FocusScope(
                node: _contentFocus,
                child: ExcludeSemantics(
                  excluding: _closing || _exited,
                  child: AbsorbPointer(
                    absorbing: _closing || _exited,
                    child: body,
                  ),
                ),
              ),
              if (_closing && !_exited)
                Positioned.fill(
                  child: BlockSemantics(
                    child: FocusScope(
                      node: _shutdownFocus,
                      autofocus: true,
                      child: Shortcuts(
                        shortcuts: const {
                          SingleActivator(LogicalKeyboardKey.escape):
                              DoNothingAndStopPropagationIntent(),
                        },
                        child: ColoredBox(
                          color: Theme.of(context).colorScheme.scrim
                              .withValues(alpha: 0.45),
                          child: Center(
                            child: AlertDialog(
                              title: Semantics(
                                liveRegion: true,
                                child: Text(
                                  (_finalizationFailed
                                          ? 'Unable to close. Please try again.'
                                          : 'Closing...')
                                      .tl,
                                ),
                              ),
                              content: _finalizationFailed
                                  ? Text(
                                      'The app is shutting down. Retry or force quit.'
                                          .tl,
                                    )
                                  : Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        TickerMode(
                                          enabled:
                                              !MediaQuery.disableAnimationsOf(
                                                context,
                                              ),
                                          child: LinearProgressIndicator(
                                            value:
                                                MediaQuery.disableAnimationsOf(
                                                  context,
                                                )
                                                ? 0.5
                                                : null,
                                          ),
                                        ),
                                        const SizedBox(height: 12),
                                        Text(
                                          _formatClosingStage(_closingStage),
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ),
                              actions: [
                                if (_finalizationFailed)
                                  TextButton(
                                    autofocus: true,
                                    onPressed: () =>
                                        unawaited(_finishFinalClose()),
                                    child: Text('Retry'.tl),
                                  ),
                                TextButton(
                                  onPressed: _forceExit,
                                  child: Text('Force Quit'.tl),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class VirtualWindowFrame extends StatefulWidget {
  const VirtualWindowFrame({super.key, required this.child});

  /// The [child] contained by the VirtualWindowFrame.
  final Widget child;

  @override
  State<StatefulWidget> createState() => _VirtualWindowFrameState();
}

class _VirtualWindowFrameState extends State<VirtualWindowFrame>
    with WindowListener {
  bool _isFocused = true;

  bool _isMaximized = false;

  bool _isFullScreen = false;

  @override
  void initState() {
    windowManager.addListener(this);
    super.initState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  Widget _buildVirtualWindowFrame(BuildContext context) {
    // GTK's transparent surface is not consistently composited by Linux
    // Wayland/X11 window managers. Keeping a transparent 4px ring around the
    // content can therefore turn the shadow area into an opaque black border.
    // Linux uses an opaque content surface as a safe fallback; other desktop
    // platforms keep the rounded custom frame and shadow.
    final linuxFallback = App.isLinux;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(
          linuxFallback || _isMaximized ? 0 : 8,
        ),
        color: linuxFallback
            ? Theme.of(context).scaffoldBackgroundColor
            : Colors.transparent,
        boxShadow: linuxFallback
            ? null
            : <BoxShadow>[
                BoxShadow(
                  color: Colors.black.toOpacity(_isFocused ? 0.4 : 0.2),
                  blurRadius: 4,
                ),
              ],
      ),
      clipBehavior: linuxFallback ? Clip.none : Clip.antiAlias,
      child: widget.child,
    );
  }

  @override
  Widget build(BuildContext context) {
    return DragToResizeArea(
      enableResizeEdges: (_isMaximized || _isFullScreen) ? [] : null,
      // Do not expose a transparent outer ring on Linux. Some compositors
      // paint that ring black instead of preserving the GTK alpha channel.
      child: App.isLinux
          ? _buildVirtualWindowFrame(context)
          : Padding(
              padding: EdgeInsets.all(_isMaximized ? 0 : 4),
              child: _buildVirtualWindowFrame(context),
            ),
    );
  }

  @override
  void onWindowFocus() {
    setState(() {
      _isFocused = true;
    });
  }

  @override
  void onWindowBlur() {
    setState(() {
      _isFocused = false;
    });
  }

  @override
  void onWindowMaximize() {
    setState(() {
      _isMaximized = true;
    });
  }

  @override
  void onWindowUnmaximize() {
    setState(() {
      _isMaximized = false;
    });
  }

  @override
  void onWindowEnterFullScreen() {
    setState(() {
      _isFullScreen = true;
    });
  }

  @override
  void onWindowLeaveFullScreen() {
    setState(() {
      _isFullScreen = false;
    });
  }
}
