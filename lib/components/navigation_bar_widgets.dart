part of 'navigation_bar.dart';

/// Only the two main panes share horizontal edges. Pushed routes and dialogs
/// have their own scopes and keep their usual directional traversal.
class _TvPaneTraversal extends ReadingOrderTraversalPolicy {
  final rail = FocusScopeNode(debugLabel: 'TV navigation');
  final content = FocusScopeNode(debugLabel: 'TV main content');

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    if (super.inDirection(currentNode, direction)) return true;

    final scope = currentNode.nearestScope;
    final FocusScopeNode target;
    if (scope == content && direction == TraversalDirection.left) {
      target = rail;
    } else if (scope == rail && direction == TraversalDirection.right) {
      target = content;
    } else {
      return false;
    }

    if (target.context == null || !target.canRequestFocus) return false;
    final previous = target.focusedChild;
    final next =
        previous != null && previous.canRequestFocus && !previous.skipTraversal
        ? previous
        : (target.traversalDescendants.isEmpty
              ? null
              : target.traversalDescendants.first);
    if (next == null) return false;
    requestFocusCallback(
      next,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    );
    return true;
  }

  void dispose() {
    rail.dispose();
    content.dispose();
  }
}

/// ①b 单药丸跨格指示器：一个药丸在整条底栏上平移，切换时前缘拉伸再回弹。
///
/// 画在 cell 行之下（cell 背景透明，药丸从下方透出）。中心动画走「格空间」
/// 下标（double），逐帧由 [dockedPillGeometry] 换算成 dp——旋转/窗口缩放时
/// 几何自动重算，无需 snap 逻辑。动画状态由本 widget 持有，在 Stack 中
/// 位置固定，跨 buildBottom 重建保持。
class _DockedPillIndicator extends StatefulWidget {
  const _DockedPillIndicator({
    required this.selectedIndex,
    required this.tabCount,
  });

  final int selectedIndex;

  final int tabCount;

  @override
  State<_DockedPillIndicator> createState() => _DockedPillIndicatorState();
}

class _DockedPillIndicatorState extends State<_DockedPillIndicator>
    with TickerProviderStateMixin {
  /// 中心位置（格空间下标），初值直接落在选中格，首帧无滑动。
  late final AnimationController _center = AnimationController.unbounded(
    vsync: this,
    value: widget.selectedIndex.toDouble(),
  );

  /// 当前拉伸量（dp），静息为 0。
  late final AnimationController _stretch = AnimationController.unbounded(
    vsync: this,
    value: 0,
  );

  @override
  void dispose() {
    _center.dispose();
    _stretch.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _DockedPillIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex == widget.selectedIndex) return;
    if (AnimationPolicy.disabledOf(context)) {
      _center.stop();
      _center.value = widget.selectedIndex.toDouble();
      _stretch.stop();
      _stretch.value = 0;
      return;
    }
    // 中心位移 + 拉伸两段，与 miuix LaunchedEffect :90-105 同序。
    // 快速连点时 animateWith 从当前值中断重起，与上游语义一致。
    _center.animateWith(
      SpringSimulation(
        dockedPillCenterSpring,
        _center.value,
        widget.selectedIndex.toDouble(),
        0,
      ),
    );
    _stretch
        .animateWith(
          SpringSimulation(
            dockedPillStretchUpSpring,
            _stretch.value,
            dockedPillStretch,
            0,
          ),
        )
        .then((_) {
          if (!mounted) return;
          _stretch.animateWith(
            SpringSimulation(dockedPillStretchDownSpring, _stretch.value, 0, 0),
          );
        });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.tabCount <= 0) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colors = Theme.of(context).colorScheme;
    final animationsDisabled = AnimationPolicy.disabledOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        return AnimatedBuilder(
          animation: Listenable.merge([_center, _stretch]),
          builder: (context, _) {
            final geometry = dockedPillGeometry(
              barWidth: constraints.maxWidth,
              tabCount: widget.tabCount,
              selectedIndex: _center.value,
              stretch: _stretch.value,
            );
            return Stack(
              children: [
                Positioned(
                  left: geometry.left,
                  top: dockedPillTopOffset,
                  width: geometry.width,
                  height: dockedPillHeight,
                  child: Container(
                    key: const Key('docked_pill'),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(dockedPillRadius),
                      color: colors.primaryContainer.withValues(
                        alpha: isDark ? 0.45 : 0.65,
                      ),
                      border: Border.all(
                        width: 0.8,
                        color: isDark
                            ? Colors.white.withValues(alpha: 0.22)
                            : colors.primary.withValues(alpha: 0.25),
                      ),
                      // Compose elevation 3dp 的近似：单层柔阴影。
                      boxShadow: animationsDisabled
                          ? const []
                          : [
                              BoxShadow(
                                color: Colors.black.withValues(
                                  alpha: isDark ? 0.35 : 0.08,
                                ),
                                blurRadius: 3,
                              ),
                            ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
