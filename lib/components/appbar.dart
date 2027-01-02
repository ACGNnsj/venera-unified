import 'package:venera_unified/foundation/animation_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/rendering.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/extensions.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

import 'effects.dart';
import 'gesture.dart';
import 'scroll.dart';

part 'appbar_tabs_render.dart';
part 'appbar_tab_view.dart';
part 'appbar_search.dart';

class Appbar extends StatefulWidget implements PreferredSizeWidget {
  const Appbar({
    required this.title,
    this.leading,
    this.actions,
    this.backgroundColor,
    this.style = AppbarStyle.blur,
    super.key,
  });

  final Widget title;

  final Widget? leading;

  final List<Widget>? actions;

  final Color? backgroundColor;

  final AppbarStyle style;

  @override
  State<Appbar> createState() => _AppbarState();

  @override
  Size get preferredSize => const Size.fromHeight(56);
}

class _AppbarState extends State<Appbar> {
  ScrollNotificationObserverState? _scrollNotificationObserver;
  bool _scrolledUnder = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scrollNotificationObserver?.removeListener(_handleScrollNotification);
    _scrollNotificationObserver = ScrollNotificationObserver.maybeOf(context);
    _scrollNotificationObserver?.addListener(_handleScrollNotification);
  }

  @override
  void dispose() {
    if (_scrollNotificationObserver != null) {
      _scrollNotificationObserver!.removeListener(_handleScrollNotification);
      _scrollNotificationObserver = null;
    }
    super.dispose();
  }

  void _handleScrollNotification(ScrollNotification notification) {
    if (notification is ScrollUpdateNotification &&
        defaultScrollNotificationPredicate(notification)) {
      final bool oldScrolledUnder = _scrolledUnder;
      final ScrollMetrics metrics = notification.metrics;
      switch (metrics.axisDirection) {
        case AxisDirection.up:
          // Scroll view is reversed
          _scrolledUnder = metrics.extentAfter > 0;
        case AxisDirection.down:
          _scrolledUnder = metrics.extentBefore > 0;
        case AxisDirection.right:
        case AxisDirection.left:
          // Scrolled under is only supported in the vertical axis, and should
          // not be altered based on horizontal notifications of the same
          // predicate since it could be a 2D scroller.
          break;
      }

      if (_scrolledUnder != oldScrolledUnder) {
        setState(() {
          // React to a change in MaterialState.scrolledUnder
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    var content = Container(
      decoration: BoxDecoration(
        color:
            widget.backgroundColor ??
            context.colorScheme.surface.toOpacity(0.86),
      ),
      height: _kAppBarHeight + padding.top,
      padding: EdgeInsets.only(
        top: padding.top,
        left: padding.left,
        right: padding.right,
      ),
      child: Row(
        children: [
          const SizedBox(width: 8),
          widget.leading ??
              Tooltip(
                message: "Back".tl,
                child: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.maybePop(context),
                ),
              ),
          const SizedBox(width: 16),
          Expanded(
            child: DefaultTextStyle(
              style: DefaultTextStyle.of(context).style.copyWith(fontSize: 20),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: widget.title,
            ),
          ),
          ...?widget.actions,
          const SizedBox(width: 8),
        ],
      ),
    );
    if (widget.style == AppbarStyle.shadow) {
      return Material(
        color: context.colorScheme.surface,
        elevation: _scrolledUnder ? 2 : 0,
        child: content,
      );
    } else {
      return BlurEffect(blur: _scrolledUnder ? 15 : 0, child: content);
    }
  }
}

enum AppbarStyle { blur, shadow }

class SliverAppbar extends StatelessWidget {
  const SliverAppbar({
    super.key,
    required this.title,
    this.leading,
    this.actions,
    this.radius = 0,
    this.style = AppbarStyle.blur,
  });

  final Widget? leading;

  final Widget title;

  final List<Widget>? actions;

  final double radius;

  final AppbarStyle style;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return SliverPersistentHeader(
      pinned: true,
      delegate: _MySliverAppBarDelegate(
        leading: leading,
        title: title,
        actions: actions,
        topPadding: padding.top,
        leftPadding: padding.left,
        rightPadding: padding.right,
        barHeight: _scaledAppBarHeight(context),
        radius: radius,
        style: style,
      ),
    );
  }
}

const _kAppBarHeight = 56.0;

double _scaledAppBarHeight(BuildContext context, {double baseFontSize = 20.0}) {
  final scaler = MediaQuery.textScalerOf(context);
  final scale = (scaler.scale(baseFontSize) / baseFontSize).clamp(1.0, 2.0);
  return _kAppBarHeight * scale;
}

class _MySliverAppBarDelegate extends SliverPersistentHeaderDelegate {
  final Widget? leading;

  final Widget title;

  final List<Widget>? actions;

  final double topPadding;

  final double leftPadding;

  final double rightPadding;

  final double barHeight;

  final double radius;

  final AppbarStyle style;

  _MySliverAppBarDelegate({
    this.leading,
    required this.title,
    this.actions,
    required this.topPadding,
    required this.leftPadding,
    required this.rightPadding,
    required this.barHeight,
    this.radius = 0,
    this.style = AppbarStyle.blur,
  });

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    var body = Padding(
      padding: EdgeInsets.only(
        top: topPadding,
        left: leftPadding,
        right: rightPadding,
      ),
      child: Row(
        children: [
          const SizedBox(width: 8),
          leading ??
              (Navigator.of(context).canPop()
                  ? Tooltip(
                      message: "Back".tl,
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => Navigator.maybePop(context),
                      ),
                    )
                  : const SizedBox()),
          const SizedBox(width: 16),
          Expanded(
            child: DefaultTextStyle(
              style: DefaultTextStyle.of(context).style.copyWith(fontSize: 20),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: title,
            ),
          ),
          ...?actions,
          const SizedBox(width: 8),
        ],
      ),
    );

    if (style == AppbarStyle.blur) {
      return SizedBox.expand(
        child: BlurEffect(
          blur: 15,
          child: Material(
            color: context.colorScheme.surface.toOpacity(0.86),
            elevation: 0,
            borderRadius: BorderRadius.circular(radius),
            child: body,
          ),
        ),
      );
    } else {
      return SizedBox.expand(
        child: Material(
          color: context.colorScheme.surface,
          elevation: shrinkOffset == 0 ? 0 : 2,
          borderRadius: BorderRadius.circular(radius),
          child: body,
        ),
      );
    }
  }

  @override
  double get maxExtent => barHeight + topPadding;

  @override
  double get minExtent => barHeight + topPadding;

  @override
  bool shouldRebuild(SliverPersistentHeaderDelegate oldDelegate) {
    return oldDelegate is! _MySliverAppBarDelegate ||
        leading != oldDelegate.leading ||
        title != oldDelegate.title ||
        actions != oldDelegate.actions ||
        topPadding != oldDelegate.topPadding ||
        leftPadding != oldDelegate.leftPadding ||
        rightPadding != oldDelegate.rightPadding ||
        barHeight != oldDelegate.barHeight ||
        radius != oldDelegate.radius ||
        style != oldDelegate.style;
  }
}

class AppTabBar extends StatefulWidget {
  const AppTabBar({
    super.key,
    this.controller,
    required this.tabs,
    this.actionButton,
    this.withUnderLine = true,
  });

  final TabController? controller;

  final List<Tab> tabs;

  final Widget? actionButton;

  final bool withUnderLine;

  @override
  State<AppTabBar> createState() => _AppTabBarState();
}

class _AppTabBarState extends State<AppTabBar> {
  TabController? _controller;
  Animation<double>? _animation;
  bool _active = true;
  bool _restoredIndex = false;
  Object? _pendingCenter;

  late List<GlobalKey> keys;

  static const _kTabHeight = 48.0;

  static const tabPadding = EdgeInsets.symmetric(horizontal: 6, vertical: 6);

  static const tabRadius = 8.0;

  _IndicatorPainter? painter;

  var scrollController = ScrollController();

  var tabBarKey = GlobalKey();

  var offsets = <double>[];

  @override
  void initState() {
    keys = widget.tabs.map((e) => GlobalKey()).toList();
    super.initState();
  }

  @override
  void dispose() {
    _pendingCenter = null;
    _animation?.removeListener(onTabChanged);
    scrollController.dispose();
    super.dispose();
  }

  @override
  void deactivate() {
    _active = false;
    _pendingCenter = null;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    _scheduleCenter();
  }

  void _bindController() {
    final next = widget.controller ?? DefaultTabController.of(context);
    if (identical(next, _controller)) return;
    _animation?.removeListener(onTabChanged);
    _pendingCenter = null;
    _controller = next;
    _animation = next.animation;
    previousIndex = null;
    offsets = [];
    _animation?.addListener(onTabChanged);
  }

  PageStorageBucket get bucket => PageStorage.of(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindController();
    if (!_restoredIndex) {
      _restoredIndex = true;
      final prevIndex = bucket.readState(context);
      if (prevIndex is int &&
          prevIndex != _controller!.index &&
          prevIndex >= 0 &&
          prevIndex < widget.tabs.length &&
          prevIndex < _controller!.length) {
        _controller!.index = prevIndex;
      }
    }
    initPainter();
    _scheduleCenter();
  }

  @override
  void didUpdateWidget(covariant AppTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (keys.length > widget.tabs.length) {
      keys.removeRange(widget.tabs.length, keys.length);
    }
    while (keys.length < widget.tabs.length) {
      keys.add(GlobalKey());
    }
    if (widget.controller != oldWidget.controller) {
      _bindController();
      initPainter();
      _scheduleCenter();
    }
  }

  void initPainter() {
    var old = painter;
    painter = _IndicatorPainter(
      controller: _controller!,
      color: context.colorScheme.primary,
      padding: tabPadding,
      radius: tabRadius,
    );
    if (old != null &&
        identical(old.controller, _controller) &&
        old.offsets != null &&
        old.itemHeight != null) {
      painter!.update(old.offsets!, old.itemHeight!);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation ?? _controller!,
      builder: buildTabBar,
    );
  }

  void _tabLayoutCallback(List<double> offsets, double itemHeight) {
    final changed = !listEquals(this.offsets, offsets);
    painter!.update(offsets, itemHeight);
    this.offsets = offsets;
    if (changed) _scheduleCenter();
  }

  void _scheduleCenter() {
    if (!_active || !mounted) return;
    final request = Object();
    final owner = _controller;
    _pendingCenter = request;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_active ||
          !identical(request, _pendingCenter) ||
          !identical(owner, _controller)) {
        return;
      }
      _pendingCenter = null;
      updateScrollOffset(owner!.index);
    });
  }

  Widget buildTabBar(BuildContext context, Widget? _) {
    var child = SmoothScrollProvider(
      controller: scrollController,
      builder: (context, controller, physics) {
        return SingleChildScrollView(
          key: const PageStorageKey('scroll'),
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.zero,
          controller: controller,
          physics: physics is BouncingScrollPhysics
              ? const ClampingScrollPhysics()
              : physics,
          child: CustomPaint(
            painter: painter,
            child: _TabRow(
              callback: _tabLayoutCallback,
              children: List.generate(widget.tabs.length, buildTab)
                ..addIfNotNull(widget.actionButton?.padding(tabPadding)),
            ),
          ).paddingHorizontal(4),
        );
      },
    );
    return Container(
      key: tabBarKey,
      height:
          _kTabHeight +
          (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0.0, 48.0),
      width: double.infinity,
      decoration: widget.withUnderLine
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: context.colorScheme.outlineVariant,
                  width: 0.6,
                ),
              ),
            )
          : null,
      child: widget.tabs.isEmpty ? const SizedBox() : child,
    );
  }

  int? previousIndex;

  void onTabChanged() {
    if (!mounted || !_active) return;
    final int i = _controller!.index;
    if (i == previousIndex) {
      return;
    }
    _scheduleCenter();
    previousIndex = i;
    bucket.writeState(context, i);
  }

  void updateScrollOffset(int i) {
    if (i < 0 ||
        i >= widget.tabs.length ||
        i + 1 >= offsets.length ||
        scrollController.positions.length != 1 ||
        !scrollController.position.hasContentDimensions) {
      return;
    }
    // try to scroll to center the tab
    final tabBarBox = tabBarKey.currentContext?.findRenderObject();
    if (tabBarBox is! RenderBox || !tabBarBox.hasSize) return;
    final double tabLeft = offsets[i];
    final double tabRight = offsets[i + 1];
    final double tabWidth = tabRight - tabLeft;
    final double tabCenter = tabLeft + tabWidth / 2;
    final double tabBarWidth = tabBarBox.size.width;
    double scrollOffset = tabCenter - tabBarWidth / 2;
    scrollOffset = scrollOffset.clamp(
      0.0,
      scrollController.position.maxScrollExtent,
    );
    if (scrollOffset == scrollController.offset) return;
    if (AnimationPolicy.disabledOf(context)) {
      scrollController.jumpTo(scrollOffset);
      return;
    }
    scrollController.animateTo(
      scrollOffset,
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
    );
  }

  void onTabClicked(int i) {
    _controller!.animateTo(
      i,
      duration: AnimationPolicy.disabledOf(context) ? Duration.zero : null,
    );
  }

  Widget buildTab(int i) {
    return ClickInkWell(
      onTap: () => onTabClicked(i),
      borderRadius: BorderRadius.circular(tabRadius),
      child: KeyedSubtree(
        key: keys[i],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: DefaultTextStyle(
            style: DefaultTextStyle.of(context).style.copyWith(
              color: i == _animation?.value.round()
                  ? context.colorScheme.primary
                  : context.colorScheme.onSurface,
              fontWeight: FontWeight.w500,
            ),
            child: widget.tabs[i],
          ),
        ),
      ),
    ).padding(tabPadding);
  }
}

class TabActionButton extends StatelessWidget {
  const TabActionButton({
    super.key,
    required this.icon,
    required this.text,
    required this.onPressed,
  });

  final Icon icon;

  final String text;

  final void Function() onPressed;

  static const _kTabHeight = 46.0;

  @override
  Widget build(BuildContext context) {
    return ClickInkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: _kTabHeight,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: IconTheme(
          data: IconThemeData(size: 20, color: context.colorScheme.primary),
          child: Row(
            children: [
              icon,
              const SizedBox(width: 8),
              Text(text, style: ts.withColor(context.colorScheme.primary)),
            ],
          ),
        ),
      ),
    );
  }
}
