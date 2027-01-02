import 'package:venera_unified/foundation/animation_policy.dart';

// ignore_for_file: deprecated_member_use
import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/legacy.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/app_page_route.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/edge_back_gesture.dart';
import 'package:venera_unified/foundation/volume_navigation.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

import 'consts.dart';
import 'layout.dart'
    show wideScreenExpandedSideBarWidth, wideScreenFoldedSideBarWidth;
import 'gesture.dart';
import 'tv_navigation.dart';

part 'navigation_bar_widgets.dart';
part 'navigation_bar_bottom.dart';
part 'navigation_bar_scopes.dart';

class PaneItemEntry {
  String label;

  IconData icon;

  IconData activeIcon;

  PaneItemEntry({
    required this.label,
    required this.icon,
    required this.activeIcon,
  });
}

class PaneActionEntry {
  String label;

  IconData icon;

  VoidCallback onTap;

  PaneActionEntry({
    required this.label,
    required this.icon,
    required this.onTap,
  });
}

class NaviPane extends StatefulWidget {
  const NaviPane({
    required this.paneItems,
    required this.paneActions,
    required this.pageBuilder,
    this.initialPage = 0,
    this.additionalObservers = const [],
    this.onPageChanged,
    required this.observer,
    required this.navigatorKey,
    super.key,
  });

  final List<PaneItemEntry> paneItems;

  final List<PaneActionEntry> paneActions;

  final Widget Function(int page) pageBuilder;

  final void Function(int index)? onPageChanged;

  final int initialPage;

  final NaviObserver observer;

  final List<NavigatorObserver> additionalObservers;

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  State<NaviPane> createState() => NaviPaneState();

  static NaviPaneState of(BuildContext context) {
    return context.findAncestorStateOfType<NaviPaneState>()!;
  }
}

typedef NaviItemTapListener = void Function(int);

// ①b 画框药丸指示器常量：照抄 miuix VeneraDockedNavBar.kt。
//
// - base 78dp（:84）、拉伸 +26dp（:96）、药丸高 38 / 圆角 19（:126/:129）、
//   阴影 3dp（:127）、描边 0.8dp（:140）、纵向偏移 8dp（:124）、
//   两侧内距 8dp（:80）。
// - 中心位移 spring：dampingRatio 0.76 + StiffnessMediumLow（:111-114）；
//   拉伸两段：先 StiffnessHigh + NoBouncy 撑开（:97），再
//   StiffnessMediumLow + 0.72 回弹（:102）；选中出字 12sp（:197）。
// Compose stiffness 名换算成值：StiffnessHigh = 10000、StiffnessMedium = 1700、
// StiffnessMediumLow = 400；damping 由 [springDamping] 从 ratio 反推。
const dockedPillBaseWidth = 78.0;

const dockedPillStretch = 26.0;

const dockedPillHeight = 38.0;

const dockedPillRadius = 19.0;

const dockedPillTopOffset = 8.0;

const dockedPillSidePadding = 8.0;

/// 从 Compose 的 dampingRatio 反推 Flutter [SpringDescription] 的 damping。
///
/// Compose 与 Flutter 都用 mass = 1 的欠阻尼弹簧：
/// damping = ratio * 2 * sqrt(stiffness)。
double springDamping(double stiffness, double ratio) =>
    ratio * 2 * math.sqrt(stiffness);

/// 药丸中心横向位移的弹簧（miuix :111-114：0.76 + MediumLow）。
SpringDescription get dockedPillCenterSpring => SpringDescription(
  mass: 1,
  stiffness: 400,
  damping: springDamping(400, 0.76),
);

/// 拉伸前半程：高速撑开（miuix :97：High + NoBouncy）。
SpringDescription get dockedPillStretchUpSpring => SpringDescription(
  mass: 1,
  stiffness: 10000,
  damping: springDamping(10000, 1),
);

/// 拉伸后半程：平滑回弹（miuix :102：MediumLow + 0.72）。
SpringDescription get dockedPillStretchDownSpring => SpringDescription(
  mass: 1,
  stiffness: 400,
  damping: springDamping(400, 0.72),
);

/// 选中文字淡入（miuix :190：Medium；Compose spring 默认 ratio 1）。
SpringDescription get dockedPillLabelInSpring => SpringDescription(
  mass: 1,
  stiffness: 1700,
  damping: springDamping(1700, 1),
);

/// 选中文字淡出（miuix :191：High；默认 ratio 1）。
SpringDescription get dockedPillLabelOutSpring => SpringDescription(
  mass: 1,
  stiffness: 10000,
  damping: springDamping(10000, 1),
);

/// 药丸几何：给定栏宽/格数/选中下标/当前拉伸量，算出药丸的左缘与宽度。
///
/// 口径抄 miuix :82-83/:108/:118-119：格宽按扣除两侧内距后均分，
/// 中心落在选中格正中，宽度 = base + 拉伸。下标取 double 以便动画中
/// 逐帧求值（弹簧在线性系统里时长与距离无关，格空间与 dp 空间等价）。
({double left, double width}) dockedPillGeometry({
  required double barWidth,
  required int tabCount,
  required double selectedIndex,
  required double stretch,
}) {
  final innerWidth = math.max(0.0, barWidth - dockedPillSidePadding * 2);
  final cellWidth = innerWidth / tabCount;
  final centerX =
      dockedPillSidePadding + cellWidth * selectedIndex + cellWidth / 2;
  final baseWidth = math.min(dockedPillBaseWidth, math.max(cellWidth, 40.0));
  final width = math.min(barWidth, baseWidth + stretch);
  final rawLeft = centerX - width / 2;
  final left = math.min(
    math.max(0.0, rawLeft),
    math.max(0.0, barWidth - width),
  );
  return (left: left, width: width);
}

class NaviPaneState extends State<NaviPane>
    with SingleTickerProviderStateMixin, WindowListener {
  final _volumeNavigationObserver = VolumeNavigationObserver();
  bool _canPop = true;
  bool _windowMinimized = false;
  bool _snapOnRestore = false;

  late int _currentPage = widget.initialPage;

  int get currentPage => _currentPage;

  set currentPage(int value) {
    if (value == _currentPage) return;
    _currentPage = value;
    widget.onPageChanged?.call(value);
  }

  void Function()? mainViewUpdateHandler;

  late AnimationController controller;

  final _tvTraversal = _TvPaneTraversal();

  final _naviItemTapListeners = <NaviItemTapListener>[];

  void addNaviItemTapListener(NaviItemTapListener listener) {
    _naviItemTapListeners.add(listener);
  }

  void removeNaviItemTapListener(NaviItemTapListener listener) {
    _naviItemTapListeners.remove(listener);
  }

  static const _kBottomBarHeight = 54.0;

  // ②b 侧栏宽唯一口径在 layout.dart；此处直接引用，不留第二份数字。
  static const _kFoldedSideBarWidth = wideScreenFoldedSideBarWidth;

  static const _kSideBarWidth = wideScreenExpandedSideBarWidth;

  static const _kTopBarHeight = 48.0;

  void onNavigatorStateChange() {
    onRebuild(context);
  }

  void updatePage(int index) {
    for (var listener in _naviItemTapListeners) {
      listener(index);
    }
    if (widget.observer.routes.length > 1) {
      widget.navigatorKey.currentState!.popUntil((route) => route.isFirst);
    }
    if (currentPage == index) {
      return;
    }
    setState(() {
      currentPage = index;
    });
    mainViewUpdateHandler?.call();
  }

  @override
  void initState() {
    controller = AnimationController(
      duration: const Duration(milliseconds: 250),
      lowerBound: 0,
      upperBound: 3,
      vsync: this,
    );
    widget.observer.addListener(onNavigatorStateChange);
    if (App.isWindows) windowManager.addListener(this);
    super.initState();
  }

  @override
  void didUpdateWidget(covariant NaviPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.observer, widget.observer)) {
      oldWidget.observer.removeListener(onNavigatorStateChange);
      if (oldWidget.navigatorKey == widget.navigatorKey) {
        widget.observer._adoptRoutes(
          oldWidget.observer,
          widget.navigatorKey.currentState,
        );
      }
      widget.observer.addListener(onNavigatorStateChange);
    }
  }

  @override
  void dispose() {
    if (App.isWindows) windowManager.removeListener(this);
    controller.dispose();
    _tvTraversal.dispose();
    widget.observer.removeListener(onNavigatorStateChange);
    widget.observer._releaseDetachedNavigator();
    mainViewUpdateHandler = null;
    _naviItemTapListeners.clear();
    super.dispose();
  }

  double targetFormContext(BuildContext context) {
    var width = MediaQuery.of(context).size.width;
    if (TvNavigation.enabledOf(context)) return width >= 960 ? 3 : 2;
    double target = 0;
    if (width > changePoint) {
      target = 2;
    }
    if (width > changePoint2) {
      target = 3;
    }
    return target;
  }

  double? animationTarget;

  @override
  void onWindowMinimize() {
    _windowMinimized = true;
    controller.stop();
  }

  @override
  void onWindowRestore() {
    if (!_windowMinimized) return;
    setState(() {
      _windowMinimized = false;
      _snapOnRestore = true;
    });
  }

  @override
  void onWindowMaximize() => onWindowRestore();

  void onRebuild(BuildContext context) {
    if (_windowMinimized) return;
    double target = targetFormContext(context);
    if (animationTarget == null ||
        _snapOnRestore ||
        AnimationPolicy.disabledOf(context)) {
      _snapOnRestore = false;
      controller.value = target;
      animationTarget = target;
      return;
    }
    if (controller.value != target || animationTarget != target) {
      if (controller.isAnimating) {
        if (animationTarget == target) {
          return;
        } else {
          controller.stop();
        }
      }
      controller.animateTo(target);
      animationTarget = target;
    }
  }

  @override
  Widget build(BuildContext context) {
    onRebuild(context);
    final mq = MediaQuery.of(context);
    final tv = TvNavigation.enabledOf(context);
    final sideInsets = (App.isMobile && mq.orientation == Orientation.landscape)
        ? EdgeInsets.only(
            left: math.max(mq.viewPadding.left, mq.systemGestureInsets.left),
            right: math.max(mq.viewPadding.right, mq.systemGestureInsets.right),
          )
        : EdgeInsets.zero;
    return _NaviPopScope(
      action: () {
        if (appNavigation.mainNavigatorKey!.currentState!.canPop()) {
          appNavigation.mainNavigatorKey!.currentState!.maybePop();
        } else {
          SystemNavigator.pop();
        }
      },
      popGesture: App.isIOS && context.width >= changePoint,
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, child) {
          final value = controller.value;
          Widget content = Stack(
            children: [
              Positioned(
                left: _kFoldedSideBarWidth * ((value - 2.0).clamp(-1.0, 0.0)),
                top: 0,
                bottom: 0,
                child: tv
                    ? FocusScope(node: _tvTraversal.rail, child: buildLeft())
                    : buildLeft(),
              ),
              Positioned.fill(
                left:
                    _kFoldedSideBarWidth * ((value - 1).clamp(0, 1)) +
                    (_kSideBarWidth - _kFoldedSideBarWidth) *
                        ((value - 2).clamp(0, 1)),
                child: buildMainView(),
              ),
            ],
          );
          if (tv) {
            content = FocusTraversalGroup(policy: _tvTraversal, child: content);
          }
          if (sideInsets != EdgeInsets.zero) {
            // 外层 Padding 已经预留了横屏挖孔空间，内层页面不应再按 MediaQuery 重复缩进。
            content = MediaQuery.removePadding(
              context: context,
              removeLeft: sideInsets.left > 0,
              removeRight: sideInsets.right > 0,
              child: Padding(padding: sideInsets, child: content),
            );
          }
          return content;
        },
      ),
    );
  }

  Widget buildMainView() {
    return _NaviHeroScope(
      key: ValueKey(widget.navigatorKey),
      child: PopScope(
        canPop: _canPop,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) {
            return;
          }
          widget.navigatorKey.currentState?.maybePop(result);
        },
        child: NotificationListener<NavigationNotification>(
          onNotification: (NavigationNotification notification) {
            final bool nextCanPop = !notification.canHandlePop;
            if (nextCanPop != _canPop) {
              setState(() {
                _canPop = nextCanPop;
              });
            }
            return false;
          },
          child: Navigator(
            observers: [
              widget.observer,
              _volumeNavigationObserver,
              ...widget.additionalObservers,
            ],
            key: widget.navigatorKey,
            onGenerateRoute: (settings) => AppPageRoute(
              preventRebuild: false,
              builder: (context) {
                return _NaviMainView(state: this);
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget buildMainViewContent() {
    return widget.pageBuilder(currentPage);
  }

  Widget buildTop() {
    return Material(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        constraints: const BoxConstraints(minHeight: _kTopBarHeight),
        width: double.infinity,
        child: Row(
          children: [
            Expanded(
              child: Text(
                widget.paneItems[currentPage].label,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            for (var action in widget.paneActions)
              Tooltip(
                message: action.label,
                child: IconButton(
                  icon: Icon(action.icon),
                  onPressed: action.onTap,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget buildBottom() {
    return Material(
      textStyle: Theme.of(context).textTheme.labelSmall,
      elevation: 0,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: _kBottomBarHeight,
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: Theme.of(context).colorScheme.outlineVariant,
                  width: 1,
                ),
              ),
            ),
            child: Stack(
              children: [
                // ①b 单药丸画在 cell 行之下。
                Positioned.fill(
                  child: _DockedPillIndicator(
                    selectedIndex: currentPage,
                    tabCount: widget.paneItems.length,
                  ),
                ),
                Row(
                  children: List<Widget>.generate(widget.paneItems.length, (
                    index,
                  ) {
                    return Expanded(
                      child: _SingleBottomNaviWidget(
                        enabled: currentPage == index,
                        entry: widget.paneItems[index],
                        onTap: () {
                          updatePage(index);
                        },
                        key: ValueKey(index),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ),
          // ①a：底部安全区吃在着色面内（miuix VeneraDockedNavBar :211），
          // 而不是栏外。今天与栏外写法像素一致，价值在底栏换独立
          // surface 色那天兑现；横向安全区仍走 :207-212，不动。
          SizedBox(height: context.padding.bottom),
        ],
      ),
    );
  }

  Widget buildLeft() {
    final value = controller.value;
    final media = MediaQuery.of(context);
    final topPadding = media.padding.top;
    final bottomPadding = media.viewPadding.bottom;
    final dividerColor = Theme.of(context).colorScheme.outlineVariant;
    const paddingHorizontal = 12.0;
    return Material(
      child: SizedBox(
        width:
            _kFoldedSideBarWidth +
            (_kSideBarWidth - _kFoldedSideBarWidth) * ((value - 2).clamp(0, 1)),
        height: double.infinity,
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                paddingHorizontal,
                topPadding + 16,
                paddingHorizontal,
                bottomPadding + 16,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  primary: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: List<Widget>.generate(
                            widget.paneItems.length,
                            (index) => _SideNaviWidget(
                              autofocus:
                                  TvNavigation.enabledOf(context) && index == 0,
                              enabled: currentPage == index,
                              entry: widget.paneItems[index],
                              showTitle: value == 3,
                              onTap: () {
                                updatePage(index);
                              },
                              key: ValueKey(index),
                            ),
                          ),
                        ),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: List<Widget>.generate(
                            widget.paneActions.length,
                            (index) => _PaneActionWidget(
                              entry: widget.paneActions[index],
                              showTitle: value == 3,
                              key: ValueKey(index + widget.paneItems.length),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: topPadding,
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: dividerColor,
                child: const SizedBox(width: 1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SideNaviWidget extends StatelessWidget {
  const _SideNaviWidget({
    required this.enabled,
    required this.entry,
    required this.onTap,
    required this.showTitle,
    this.autofocus = false,
    super.key,
  });

  final bool enabled;

  final PaneItemEntry entry;

  final VoidCallback onTap;

  final bool showTitle;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final icon = Icon(enabled ? entry.activeIcon : entry.icon);
    return Tooltip(
      message: entry.label,
      excludeFromSemantics: showTitle,
      child: ClickInkWell(
        autofocus: autofocus,
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: AnimatedContainer(
          duration: _navAnim(context, const Duration(milliseconds: 180)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            color: enabled ? colorScheme.primaryContainer : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: showTitle
              ? Row(
                  children: [
                    icon,
                    const SizedBox(width: 12),
                    Expanded(child: Text(entry.label)),
                  ],
                )
              : Align(alignment: Alignment.centerLeft, child: icon),
        ),
      ),
    ).paddingVertical(4);
  }
}

class _PaneActionWidget extends StatelessWidget {
  const _PaneActionWidget({
    required this.entry,
    required this.showTitle,
    super.key,
  });

  final PaneActionEntry entry;

  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(entry.icon);
    return Tooltip(
      message: entry.label,
      excludeFromSemantics: showTitle,
      child: ClickInkWell(
        onTap: entry.onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: _navAnim(context, const Duration(milliseconds: 180)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          constraints: const BoxConstraints(minHeight: 48),
          child: showTitle
              ? Row(
                  children: [
                    icon,
                    const SizedBox(width: 12),
                    Expanded(child: Text(entry.label)),
                  ],
                )
              : Align(alignment: Alignment.centerLeft, child: icon),
        ),
      ),
    ).paddingVertical(4);
  }
}

class _NaviMainView extends StatefulWidget {
  const _NaviMainView({required this.state});

  final NaviPaneState state;

  @override
  State<_NaviMainView> createState() => _NaviMainViewState();
}

class _NaviMainViewState extends State<_NaviMainView> {
  NaviPaneState get state => widget.state;

  // A quick right press after selecting a tab must skip the fading page.
  static Widget _tvPageLayout(Widget? current, List<Widget> outgoing) =>
      AnimatedSwitcher.defaultLayoutBuilder(
        current == null
            ? null
            : ExcludeFocus(key: current.key, excluding: false, child: current),
        [for (final page in outgoing) ExcludeFocus(key: page.key, child: page)],
      );

  @override
  void initState() {
    state.mainViewUpdateHandler = _update;
    super.initState();
  }

  void _update() => setState(() {});

  void _detach(NaviPaneState previous) {
    if (previous.mainViewUpdateHandler == _update) {
      previous.mainViewUpdateHandler = null;
    }
  }

  @override
  void didUpdateWidget(covariant _NaviMainView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.state, state)) {
      _detach(oldWidget.state);
      state.mainViewUpdateHandler = _update;
    }
  }

  @override
  void dispose() {
    _detach(state);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var shouldShowAppBar = state.controller.value < 2;
    final tv = TvNavigation.enabledOf(context);
    final view = Column(
      children: [
        if (shouldShowAppBar) state.buildTop().paddingTop(context.padding.top),
        Expanded(
          // Preserve the active page state when shouldShowAppBar toggles.
          key: const ValueKey('navi-main-expanded'),
          child: MediaQuery.removePadding(
            context: context,
            removeTop: shouldShowAppBar,
            child: AnimatedSwitcher(
              duration: _navAnim(context, fastAnimationDuration),
              layoutBuilder: tv
                  ? _tvPageLayout
                  : AnimatedSwitcher.defaultLayoutBuilder,
              child: state.buildMainViewContent(),
            ),
          ),
        ),
        if (shouldShowAppBar) state.buildBottom(),
      ],
    );
    return tv
        ? FocusScope(node: state._tvTraversal.content, child: view)
        : view;
  }
}

Duration _navAnim(BuildContext c, Duration d) =>
    AnimationPolicy.durationOf(c, d);
