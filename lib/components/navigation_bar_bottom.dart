part of 'navigation_bar.dart';

class _SingleBottomNaviWidget extends StatefulWidget {
  const _SingleBottomNaviWidget({
    required this.enabled,
    required this.entry,
    required this.onTap,
    super.key,
  });

  final bool enabled;

  final PaneItemEntry entry;

  final VoidCallback onTap;

  @override
  State<_SingleBottomNaviWidget> createState() =>
      _SingleBottomNaviWidgetState();
}

class _SingleBottomNaviWidgetState extends State<_SingleBottomNaviWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController controller;
  late final _tooltipKey = GlobalKey<TooltipState>();

  bool isHovering = false;

  void _onOhosTooltipTriggered() {
    // Flutter OH skips haptics in Feedback.forLongPress. Match Android's
    // single pulse when the tooltip first opens.
    if (_tooltipKey.currentState?.ensureTooltipVisible() == true) {
      HapticFeedback.vibrate().ignore();
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _SingleBottomNaviWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      if (AnimationPolicy.disabledOf(context)) {
        controller.stop();
        controller.value = widget.enabled ? 1 : 0;
        return;
      }
      // ①b 选中出字：淡入/淡出走上游弹簧（miuix :190-191）。
      if (widget.enabled) {
        controller.animateWith(
          SpringSimulation(dockedPillLabelInSpring, controller.value, 1, 0),
        );
      } else {
        controller.animateWith(
          SpringSimulation(dockedPillLabelOutSpring, controller.value, 0, 0),
        );
      }
    }
  }

  @override
  void initState() {
    super.initState();
    controller = AnimationController(
      value: widget.enabled ? 1 : 0,
      vsync: this,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: controller,
      builder: (context, child) {
        return MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (details) => setState(() => isHovering = true),
          onExit: (details) => setState(() => isHovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onTap,
            child: buildContent(),
          ),
        );
      },
    );
  }

  Widget buildContent() {
    final value = controller.value;
    // 弹簧动画只渐近 0 永不到 0；低于 epsilon 即视为消失摘除，
    // 否则无形文字常驻树（单测抓到）。
    final labelValue = value < 0.01 ? 0.0 : value;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // miuix :153-158：选中 primary，未选中 onSurface 降 alpha。
    final contentColor = Color.lerp(
      colorScheme.onSurface.withValues(alpha: isDark ? 0.55 : 0.45),
      colorScheme.primary,
      value,
    )!;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxContentWidth = math.max(0.0, constraints.maxWidth - 8);
        final iconSize = 21 + value;
        final availableLabelWidth = math.min(
          64.0,
          maxContentWidth - iconSize - 4,
        );
        final showLabel = labelValue > 0 && availableLabelWidth >= 16;
        final tooltipTheme = App.isOhos ? TooltipTheme.of(context) : null;
        final useOhosFeedback =
            tooltipTheme != null &&
            tooltipTheme.enableFeedback != false &&
            (tooltipTheme.triggerMode ?? TooltipTriggerMode.longPress) ==
                TooltipTriggerMode.longPress;

        return Tooltip(
          key: useOhosFeedback ? _tooltipKey : null,
          message: widget.entry.label,
          excludeFromSemantics: true,
          enableFeedback: useOhosFeedback ? false : null,
          onTriggered: useOhosFeedback ? _onOhosTooltipTriggered : null,
          child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: math.min(64.0, maxContentWidth),
                  height: 28,
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.all(Radius.circular(32)),
                    color: isHovering
                        ? colorScheme.surfaceContainer
                        : Colors.transparent,
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: maxContentWidth),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        widget.enabled
                            ? widget.entry.activeIcon
                            : widget.entry.icon,
                        size: iconSize,
                        color: contentColor,
                        semanticLabel: showLabel ? null : widget.entry.label,
                      ),
                      if (showLabel) ...[
                        const SizedBox(width: 4),
                        Flexible(
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: availableLabelWidth,
                            ),
                            child: Text(
                              widget.entry.label,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: contentColor.withValues(
                                  alpha: labelValue,
                                ),
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              softWrap: false,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class NaviObserver extends NavigatorObserver implements Listenable {
  var routes = Queue<Route>();
  NavigatorState? _owner;

  void _adoptRoutes(NaviObserver previous, NavigatorState? owner) {
    _owner = owner;
    routes
      ..clear()
      ..addAll(previous.routes.where((route) => route.navigator == owner));
    previous._owner = null;
    previous.routes.clear();
  }

  void _releaseDetachedNavigator() {
    if (navigator == null) {
      _owner = null;
      routes.clear();
    }
  }

  void _bindNavigator() {
    if (!identical(_owner, navigator)) {
      _owner = navigator;
      routes.clear();
    }
  }

  int get pageCount {
    int count = 0;
    for (var route in routes) {
      if (route is AppPageRoute) {
        count++;
      }
    }
    return count;
  }

  @override
  void didPop(Route route, Route? previousRoute) {
    _bindNavigator();
    routes.remove(route);
    notifyListeners();
  }

  @override
  void didPush(Route route, Route? previousRoute) {
    _bindNavigator();
    routes.addLast(route);
    notifyListeners();
  }

  @override
  void didRemove(Route route, Route? previousRoute) {
    _bindNavigator();
    routes.remove(route);
    notifyListeners();
  }

  @override
  void didReplace({Route? newRoute, Route? oldRoute}) {
    _bindNavigator();
    final stack = routes.toList();
    final index = oldRoute == null ? -1 : stack.indexOf(oldRoute);
    if (index >= 0) {
      if (newRoute == null) {
        stack.removeAt(index);
      } else {
        stack[index] = newRoute;
      }
      routes
        ..clear()
        ..addAll(stack);
    } else if (newRoute != null) {
      routes.addLast(newRoute);
    }
    notifyListeners();
  }

  List<VoidCallback> listeners = [];

  @override
  void addListener(VoidCallback listener) {
    listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listeners.remove(listener);
  }

  void notifyListeners() {
    for (final listener in List<VoidCallback>.of(listeners)) {
      if (listeners.contains(listener)) listener();
    }
  }
}
