import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/comic_cover_store.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_work.dart';
import 'package:venera_unified/foundation/tap_grid.dart';
import 'package:venera_unified/foundation/translations.dart';

import 'clipboard_image.dart';
import 'gesture_port.dart';
import 'gesture_request.dart';
import 'image_action.dart';
import 'image_export.dart';
import 'image_read.dart';
import 'image_save.dart';
import 'reader_tap_scope.dart';

class ReaderGestureDetector extends StatefulWidget {
  const ReaderGestureDetector({
    super.key,
    required this.imageWork,
    required this.changes,
    required this.createRequest,
    required this.onPortChanged,
    required this.isMenuOpen,
    required this.isMenuLocked,
    required this.toggleMenu,
    required this.openSettings,
    required this.openChapters,
    this.isMobileOverride,
    required this.child,
  });
  final ImageWork imageWork;
  final Listenable changes;
  final ReaderGestureRequest? Function() createRequest;
  final void Function(ReaderGesturePort port, bool attached) onPortChanged;
  final bool Function() isMenuOpen;
  final bool Function() isMenuLocked;
  final VoidCallback toggleMenu, openSettings, openChapters;
  @visibleForTesting
  final bool? isMobileOverride;
  final Widget child;
  @override
  State<ReaderGestureDetector> createState() => ReaderGestureDetectorState();
}

class ReaderGestureDetectorState extends State<ReaderGestureDetector>
    implements ReaderGesturePort {
  static const _doubleTapDelay = Duration(milliseconds: 200);
  static const _longPressDelay = Duration(milliseconds: 250);
  static const _imageMenuDelay = Duration(milliseconds: 700);
  static const _distanceSquared = 20.0 * 20.0;
  static const _imageMenuSlopSquared = 10.0 * 10.0;
  late TapGestureRecognizer _recognizer;
  final _pointers = <int>{};
  final _dragListeners = <ReaderDragListener>{};
  List<ReaderDragListener> _drag = [];
  ReaderGestureRequest? _sequence, _tapTarget;
  ({ReaderGestureRequest request, Offset global, Offset local})? _pendingTap;
  Timer? _tapTimer, _longPressTimer, _imageMenuTimer;
  VoidCallback? _releasePause, _releaseZoom;
  int? _primaryPointer;
  Offset _movement = Offset.zero;
  Offset _lastPosition = Offset.zero;
  Offset? _imageMenuOrigin;
  bool _imageMenuReady = false;
  bool _longPressUsed = false, _ignoreNextTap = false, _inactive = false;

  void _cancelImageMenu() {
    _imageMenuTimer?.cancel();
    _imageMenuTimer = null;
    _imageMenuOrigin = null;
    _imageMenuReady = false;
  }

  bool _disposed = false;
  int _generation = 0;
  final _contextMenus = MenuRouteController();

  bool _accepts(ReaderGestureRequest request) =>
      mounted && !_inactive && !_disposed && request.isCurrent();

  TapGestureRecognizer _createRecognizer() => TapGestureRecognizer()
    ..onTapUp = _onTapUp
    ..onSecondaryTapUp = (event) {
      final request = _tapTarget;
      _tapTarget = null;
      if (request != null && _accepts(request)) {
        _showMenu(request, event.globalPosition);
      }
    };

  @override
  void initState() {
    super.initState();
    _recognizer = _createRecognizer();
    widget.changes.addListener(_checkTarget);
    widget.onPortChanged(this, true);
  }

  @override
  void didUpdateWidget(ReaderGestureDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.changes, widget.changes)) {
      _contextMenus.close();
      oldWidget.changes.removeListener(_checkTarget);
      widget.changes.addListener(_checkTarget);
      _retire();
    }
    if (oldWidget.onPortChanged != widget.onPortChanged) {
      _contextMenus.close();
      oldWidget.onPortChanged(this, false);
      _retire();
      widget.onPortChanged(this, true);
    }
    if (!identical(oldWidget.imageWork, widget.imageWork)) {
      _contextMenus.close();
      _retire();
    }
    _checkTarget();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    ModalRoute.of(context);
    _checkTarget();
  }

  void _checkTarget() {
    _contextMenus.revalidate();
    if ((_sequence != null && !_accepts(_sequence!)) ||
        (_tapTarget != null && !_accepts(_tapTarget!)) ||
        (_pendingTap != null && !_accepts(_pendingTap!.request))) {
      _retire();
    }
  }

  @override
  void deactivate() {
    _inactive = true;
    _contextMenus.close();
    _retire();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _inactive = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _contextMenus.dispose();
    widget.changes.removeListener(_checkTarget);
    widget.onPortChanged(this, false);
    _retire();
    _recognizer.dispose();
    _dragListeners.clear();
    super.dispose();
  }

  void _retire() {
    _generation++;
    cancelPendingTap();
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _sequence = _tapTarget = null;
    _primaryPointer = null;
    _pointers.clear();
    final releaseZoom = _releaseZoom, releasePause = _releasePause;
    _releaseZoom = _releasePause = null;
    final drag = _drag;
    _drag = [];
    _cancelImageMenu();
    _longPressUsed = false;
    _ignoreNextTap = false;
    _movement = Offset.zero;
    if (!_disposed) {
      _recognizer.dispose();
      _recognizer = _createRecognizer();
    }
    try {
      releaseZoom?.call();
    } finally {
      try {
        for (final listener in drag) {
          listener.onCancel?.call();
        }
      } finally {
        releasePause?.call();
      }
    }
  }

  @override
  void ignoreNextTap() {
    cancelPendingTap();
    _ignoreNextTap = true;
  }

  @override
  void clearIgnoreNextTap() {
    _ignoreNextTap = false;
  }

  @override
  void cancelPendingTap() {
    _tapTimer?.cancel();
    _tapTimer = null;
    _pendingTap = null;
  }

  @override
  void cancelMenuRequests() {
    cancelPendingTap();
    _tapTarget = null;
    _contextMenus.close();
  }

  @override
  void addDragListener(ReaderDragListener listener) {
    _dragListeners.add(listener);
  }

  @override
  void removeDragListener(ReaderDragListener listener) {
    _dragListeners.remove(listener);
  }

  void _onDown(PointerDownEvent event) {
    if (event.position == Offset.zero) {
      cancelPendingTap();
      return;
    }
    final request = widget.createRequest();
    if (request == null || !_accepts(request)) return;
    if (_sequence != null && _sequence!.identity != request.identity) _retire();
    _sequence = request;
    _pointers.add(event.pointer);
    _releasePause ??= request.acquirePause();
    if (!_accepts(request)) {
      _retire();
      return;
    }
    if (_ignoreNextTap) {
      _ignoreNextTap = false;
      return;
    }
    if (_pointers.length > 1) {
      cancelPendingTap();
      _cancelImageMenu();
      _longPressTimer?.cancel();
      _tapTarget = null;
      _primaryPointer = null;
      final releaseZoom = _releaseZoom;
      _releaseZoom = null;
      releaseZoom?.call();
      _finishDrag(cancelled: true);
      return;
    }
    _cancelImageMenu();
    _primaryPointer = event.pointer;
    _tapTarget = request;
    _movement = Offset.zero;
    _lastPosition = event.position;
    _longPressUsed = false;
    _recognizer.addPointer(event);
    _longPressTimer?.cancel();
    final isImageMenu =
        request.preferences.longPressAction == 'menu' &&
        event.kind != PointerDeviceKind.mouse;
    if (isImageMenu) {
      _imageMenuOrigin = event.position;
      _imageMenuTimer = Timer(_imageMenuDelay, () {
        _imageMenuTimer = null;
        if (!_accepts(request)) {
          _retire();
          return;
        }
        if (_primaryPointer != event.pointer ||
            _pointers.length != 1 ||
            _drag.isNotEmpty ||
            _imageMenuOrigin == null ||
            _movement.distanceSquared > _imageMenuSlopSquared ||
            widget.isMenuLocked()) {
          return;
        }
        // A held finger can still start a swipe. Only commit on release.
        cancelPendingTap();
        _longPressUsed = true;
        _imageMenuReady = true;
        if ((widget.isMobileOverride ?? App.isMobile) &&
            request.preferences.imageMenuHaptics) {
          unawaited(HapticFeedback.lightImpact().catchError((Object _) {}));
        }
      });
    }
    _longPressTimer = Timer(_longPressDelay, () {
      _longPressTimer = null;
      if (!_accepts(request)) {
        _retire();
        return;
      }
      if (_primaryPointer != event.pointer || _pointers.length != 1) return;
      if (_movement.distanceSquared < _distanceSquared) {
        if (isImageMenu) return;
        cancelPendingTap();
        _longPressUsed = true;
        switch (request.preferences.longPressAction) {
          case 'zoom':
            final viewport = request.viewport;
            if (viewport != null) {
              _releaseZoom = () => viewport.handleLongPressUp(_lastPosition);
              viewport.handleLongPressDown(event.position);
            }
          case 'autoReading':
            request.toggleAutomaticReading();
        }
      } else {
        cancelPendingTap();
        _cancelImageMenu();
        _longPressUsed = true;
        final generation = _generation;
        _drag = List.of(_dragListeners);
        for (final listener in List.of(_drag)) {
          if (generation != _generation) return;
          if (!_accepts(request)) {
            _retire();
            return;
          }
          if (!_dragListeners.contains(listener)) continue;
          listener.onStart?.call(event.position);
          if (generation == _generation &&
              _accepts(request) &&
              _dragListeners.contains(listener)) {
            listener.onMove?.call(_movement);
          }
        }
      }
    });
  }

  void _onMove(PointerMoveEvent event) {
    final request = _sequence;
    if (request == null || !_pointers.contains(event.pointer)) return;
    if (!_accepts(request)) {
      _retire();
      return;
    }
    if (event.pointer == _primaryPointer) {
      _movement += event.delta;
      _lastPosition = event.position;
      if (_imageMenuOrigin != null &&
          _movement.distanceSquared > _imageMenuSlopSquared) {
        _cancelImageMenu();
      }
    }
    for (final listener in List.of(_drag)) {
      if (!_drag.contains(listener)) continue;
      if (!_accepts(request)) {
        _retire();
        return;
      }
      if (_dragListeners.contains(listener)) listener.onMove?.call(event.delta);
    }
  }

  void _finishPointer(PointerEvent event, {required bool cancelled}) {
    if (!_pointers.remove(event.pointer)) return;
    final request = _sequence;
    if (request == null || !_accepts(request)) {
      _retire();
      return;
    }
    if (event.pointer == _primaryPointer) {
      _longPressTimer?.cancel();
      _longPressTimer = null;
      _primaryPointer = null;
      _lastPosition = event.position;
      final menuOrigin = _imageMenuOrigin;
      final openImageMenu =
          !cancelled &&
          _imageMenuReady &&
          menuOrigin != null &&
          (event.position - menuOrigin).distanceSquared <=
              _imageMenuSlopSquared &&
          request.preferences.longPressAction == 'menu' &&
          !widget.isMenuLocked();
      _cancelImageMenu();
      try {
        final releaseZoom = _releaseZoom;
        _releaseZoom = null;
        releaseZoom?.call();
        _finishDrag(cancelled: cancelled || !_accepts(request));
      } finally {
        if (cancelled) {
          cancelPendingTap();
          _tapTarget = null;
        }
        _releaseCompletedPointers();
      }
      if (openImageMenu && _accepts(request)) {
        _showMenu(request, menuOrigin);
      }
    }
    _releaseCompletedPointers();
  }

  void _finishDrag({required bool cancelled}) {
    final generation = _generation;
    final request = _sequence;
    final drag = _drag;
    _drag = [];
    for (final listener in drag) {
      if (!_dragListeners.contains(listener)) continue;
      if (cancelled ||
          generation != _generation ||
          request == null ||
          !_accepts(request)) {
        listener.onCancel?.call();
      } else {
        listener.onEnd?.call();
      }
    }
  }

  void _releaseCompletedPointers() {
    if (_pointers.isEmpty) {
      final release = _releasePause;
      _releasePause = null;
      _sequence = null;
      release?.call();
    }
  }

  void _onTapUp(TapUpDetails event) {
    final request = _tapTarget;
    _tapTarget = null;
    if (request == null || !_accepts(request)) return;
    if (event.globalPosition == Offset.zero &&
        event.localPosition == Offset.zero) {
      cancelPendingTap();
      return;
    }
    if (_longPressUsed) {
      _longPressUsed = false;
      return;
    }
    final box = context.findRenderObject()! as RenderBox;
    final local = box.globalToLocal(event.globalPosition);
    if (!request.preferences.enableDoubleTapToZoom) {
      _tap(request, event.globalPosition, local);
      return;
    }
    final previous = _pendingTap;
    cancelPendingTap();
    if (previous != null && _accepts(previous.request)) {
      if (previous.request.identity == request.identity &&
          (event.globalPosition - previous.global).distanceSquared <
              _distanceSquared) {
        request.viewport?.handleDoubleTap(event.globalPosition);
        return;
      }
      _tap(previous.request, previous.global, previous.local);
    }
    if (!_accepts(request)) return;
    final pending = (
      request: request,
      global: event.globalPosition,
      local: local,
    );
    _pendingTap = pending;
    _tapTimer = Timer(_doubleTapDelay, () {
      if (_pendingTap != pending) return;
      cancelPendingTap();
      if (_accepts(request)) _tap(request, pending.global, pending.local);
    });
  }

  void _tap(ReaderGestureRequest request, Offset global, Offset local) {
    if (!_accepts(request)) return;
    final viewport = request.viewport;
    if (viewport?.handleOnTap(global) == true || !_accepts(request)) return;
    if (_handleTapGrid(request, local)) return;
    if (widget.isMenuOpen()) {
      widget.toggleMenu();
      return;
    }
    if (request.onCommentsPage) return;
    if (viewport != null && request.preferences.enableTapToTurnPages) {
      final size = (context.findRenderObject()! as RenderBox).size;
      final coordinate = request.vertical ? local.dy : local.dx;
      final extent = request.vertical ? size.height : size.width;
      if (coordinate < extent * 0.3 || coordinate > extent * 0.7) {
        var forward = coordinate > extent * 0.7;
        if (request.reversed) forward = !forward;
        if (request.preferences.reverseTapToTurnPages) forward = !forward;
        request.turnPage(forward);
        return;
      }
    }
    if (!widget.isMenuLocked()) widget.toggleMenu();
  }

  /// A valid, enabled grid consumes every single tap, including no-op cells.
  /// The image viewport gets first refusal (e.g. while scrolling).
  bool _handleTapGrid(ReaderGestureRequest request, Offset local) {
    final profile = TapGridProfile.parse(request.preferences.tapZoneGrid);
    if (profile == null || !profile.enabled) return false;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return true;
    final index = tapGridIndex(local, box.size);
    if (index == null) return true;
    final action = profile.actions[index];
    if (action == TapGridAction.none) return true;
    // A tap capable of doing something still dismisses open chrome first.
    if (widget.isMenuOpen()) {
      widget.toggleMenu();
      return true;
    }
    switch (action) {
      case TapGridAction.prev:
        if (request.viewport != null) request.turnPage(false);
      case TapGridAction.next:
        if (request.viewport != null) request.turnPage(true);
      case TapGridAction.toolbar:
        if (!request.onCommentsPage && !widget.isMenuLocked()) {
          widget.toggleMenu();
        }
      case TapGridAction.none:
        break;
    }
    return true;
  }

  void _showMenu(ReaderGestureRequest request, Offset location) {
    if (!_accepts(request) || widget.isMenuLocked()) return;
    final image = request.canUseImage
        ? request.viewport?.getImageReadByOffset(location)
        : null;
    final selection = image == null
        ? null
        : request.imageSelection?.call(image);
    final settings = widget.openSettings, chapters = widget.openChapters;
    void invoke(VoidCallback action) {
      if (_accepts(request) && !widget.isMenuLocked()) action();
    }

    _contextMenus.show(
      context,
      location,
      [
        MenuEntry(
          icon: Icons.settings,
          text: 'Settings'.tl,
          onClick: () => invoke(settings),
        ),
        MenuEntry(
          icon: Icons.menu,
          text: 'Chapters'.tl,
          onClick: () => invoke(chapters),
        ),
        MenuEntry(
          icon: Icons.fullscreen,
          text: 'Fullscreen'.tl,
          onClick: () => invoke(request.fullscreen),
        ),
        MenuEntry(
          icon: Icons.exit_to_app,
          text: 'Exit'.tl,
          onClick: () {
            if (_accepts(request) && !widget.isMenuLocked()) {
              unawaited(request.exit());
            }
          },
        ),
        if (App.isDesktop && request.canUseImage)
          MenuEntry(
            icon: Icons.copy,
            text: 'Copy Image'.tl,
            onClick: () => unawaited(
              _useImage(
                request,
                image,
                selection,
                (image) => writeImageToClipboard(image.bytes),
              ),
            ),
          ),
        if (request.canUseImage)
          MenuEntry(
            icon: Icons.download_outlined,
            text: 'Save Image'.tl,
            onClick: () => unawaited(
              _useImage(request, image, selection, (image) async {
                await saveReaderImageForWindow(
                  context,
                  filename: image.filename,
                  data: image.bytes,
                );
              }),
            ),
          ),
        if (request.canUseImage)
          MenuEntry(
            icon: Icons.save_as_outlined,
            text: 'Save image as'.tl,
            onClick: () => unawaited(
              _useImage(request, image, selection, (image) async {
                await saveReaderImageForWindow(
                  context,
                  filename: image.filename,
                  data: image.bytes,
                  chooseLocation: true,
                );
              }),
            ),
          ),
        if (request.canUseImage &&
            selection?.resolvedCoverSourceKey != null &&
            !isComicCollectionSourceKey(selection!.resolvedCoverSourceKey))
          MenuEntry(
            icon: Icons.photo_album_outlined,
            text: 'Set as cover'.tl,
            onClick: () => unawaited(
              _useImage(request, image, selection, (exported) async {
                await ComicCoverStore.setBytes(
                  selection.resolvedCoverSourceKey!,
                  selection.comicId,
                  exported.bytes,
                );
                if (mounted) {
                  context.showMessage(message: 'Cover updated'.tl);
                }
              }),
            ),
          ),
      ],
      isValid: () =>
          mounted &&
          !_inactive &&
          !_disposed &&
          !widget.isMenuLocked() &&
          request.isTargetCurrent(),
      changes: Listenable.merge([widget.changes, request.targetChanges]),
    );
  }

  Future<void> _useImage(
    ReaderGestureRequest request,
    ReaderImageRead? image,
    ReaderImageSelection? selection,
    Future<void> Function(ReaderImageExport) consume,
  ) async {
    if (!_accepts(request) ||
        widget.isMenuLocked() ||
        !request.canUseImage ||
        request.viewport == null) {
      return;
    }
    await useReaderImage(
      work: widget.imageWork,
      read: () => selection == null ? Future.value(null) : image!.read(),
      isCurrent: () => _accepts(request),
      consume: (bytes) => consume(ReaderImageExport(selection!, bytes)),
      onMissing: () {
        if (mounted) context.showMessage(message: 'No Image'.tl);
      },
      onError: (error) {
        if (mounted) context.showMessage(message: error.toString());
      },
    );
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _onDown,
    onPointerMove: _onMove,
    onPointerUp: (event) => _finishPointer(event, cancelled: false),
    onPointerCancel: (event) => _finishPointer(event, cancelled: true),
    onPointerSignal: (event) {
      final request = widget.createRequest();
      if (request == null || !_accepts(request)) return;
      request.stopAutomaticReading();
      if (event is PointerScrollEvent &&
          !HardwareKeyboard.instance.isControlPressed) {
        request.turnWheel(event.scrollDelta.dy > 0);
      }
    },
    child: ReaderTapScope(ignoreNextTap: ignoreNextTap, child: widget.child),
  );
}
