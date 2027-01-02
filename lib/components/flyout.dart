import 'package:venera_unified/foundation/animation_policy.dart';

import 'dart:math' as math;

import 'package:venera_unified/foundation/operation_failure.dart';

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

import 'consts.dart';
import 'effects.dart';
import 'gesture.dart';

const minFlyoutWidth = 256.0;
const minFlyoutHeight = 128.0;

/// The widest a flyout can grow on this screen: FlyoutContent sizes to its
/// content, so placement must reserve this width, not just the minimum,
/// or wide content overflows the right screen edge.
double _flyoutContentMaxWidth(MediaQueryData media) {
  final available = math.max(
    0.0,
    media.size.width - media.padding.horizontal - 32,
  );
  return math.min(400.0, available);
}

class FlyoutController {
  Function? _show;

  void show() {
    if (_show == null) {
      throw OperationFailure.message(
        "FlyoutController is not attached to a Flyout",
      );
    }
    _show!();
  }
}

class Flyout extends StatefulWidget {
  const Flyout({
    super.key,
    required this.flyoutBuilder,
    required this.child,
    this.enableTap = false,
    this.enableDoubleTap = false,
    this.enableLongPress = false,
    this.enableSecondaryTap = false,
    this.withInkWell = false,
    this.borderRadius = 0,
    this.controller,
    this.navigator,
  });

  final WidgetBuilder flyoutBuilder;

  final Widget child;

  final bool enableTap;

  final bool enableDoubleTap;

  final bool enableLongPress;

  final bool enableSecondaryTap;

  final bool withInkWell;

  final double borderRadius;

  final NavigatorState? navigator;

  final FlyoutController? controller;

  @override
  State<Flyout> createState() => FlyoutState();

  static FlyoutState of(BuildContext context) {
    return context.findAncestorStateOfType<FlyoutState>()!;
  }
}

class FlyoutState extends State<Flyout> {
  @override
  void initState() {
    if (widget.controller != null) {
      widget.controller?._show = show;
    }
    super.initState();
  }

  @override
  void didChangeDependencies() {
    if (widget.controller != null) {
      widget.controller?._show = show;
    }
    super.didChangeDependencies();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.withInkWell) {
      return ClickInkWell(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        onTap: widget.enableTap ? show : null,
        onDoubleTap: widget.enableDoubleTap ? show : null,
        onLongPress: widget.enableLongPress ? show : null,
        child: widget.child,
      );
    }
    return GestureDetector(
      onTap: widget.enableTap ? show : null,
      onDoubleTap: widget.enableDoubleTap ? show : null,
      onLongPress: widget.enableLongPress ? show : null,
      onSecondaryTap: widget.enableSecondaryTap ? show : null,
      child: widget.child,
    );
  }

  void show() {
    var renderBox = context.findRenderObject() as RenderBox;
    var rect = renderBox.localToGlobal(Offset.zero) & renderBox.size;
    var navigator =
        widget.navigator ?? Navigator.of(context, rootNavigator: true);
    final animationPolicy = AnimationPolicy.maybeOf(context);
    final themes = InheritedTheme.capture(from: context, to: navigator.context);
    navigator.push(
      PageRouteBuilder(
        fullscreenDialog: true,
        barrierDismissible: true,
        opaque: false,
        transitionDuration: AnimationPolicy.durationOf(
          context,
          fastAnimationDuration,
        ),
        reverseTransitionDuration: AnimationPolicy.durationOf(
          context,
          fastAnimationDuration,
        ),
        pageBuilder: (context, animation, secondaryAnimation) {
          final media = MediaQuery.of(context);
          var left = rect.left;
          var top = rect.bottom;

          final rightLimit = media.size.width - media.padding.right;
          final bottomInset = media.padding.bottom + media.viewInsets.bottom;
          final bottomLimit = media.size.height - bottomInset;
          final reservedWidth = _flyoutContentMaxWidth(media);
          var rightAligned = false;
          if (left + reservedWidth > rightLimit) {
            if (rect.right - reservedWidth >= media.padding.left) {
              // Anchor the flyout's right edge to the trigger so short
              // content does not leave a gap next to the screen edge.
              rightAligned = true;
            } else {
              left = rightLimit - reservedWidth;
            }
          }
          if (!rightAligned && left < media.padding.left) {
            left = media.padding.left;
          }
          if (top + minFlyoutHeight > bottomLimit) {
            top = bottomLimit - minFlyoutHeight;
          }
          if (top < media.padding.top) {
            top = media.padding.top;
          }

          Widget transition(
            BuildContext context,
            Animation<double> animation,
            Animation<double> secondaryAnimation,
            Widget flyout,
          ) {
            return SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, -0.05),
                end: const Offset(0, 0),
              ).animate(animation),
              child: flyout,
            );
          }

          return Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (ModalRoute.of(context)?.isCurrent == true) {
                      navigator.maybePop();
                    }
                  },
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      animation,
                      animationPolicy?.listenable,
                    ]),
                    builder: (context, child) {
                      return ColoredBox(
                        color: Colors.black.toOpacity(
                          animationPolicy?.animationsDisabled() == true
                              ? 0
                              : 0.3 * animation.value,
                        ),
                      );
                    },
                  ),
                ),
              ),
              Positioned(
                left: rightAligned ? null : left,
                right: rightAligned
                    ? math.max(
                        media.size.width - rect.right,
                        media.padding.right,
                      )
                    : 0,
                top: top,
                bottom: bottomInset,
                child: transition(
                  context,
                  animation,
                  secondaryAnimation,
                  Align(
                    alignment: rightAligned
                        ? Alignment.topRight
                        : Alignment.topLeft,
                    child: themes.wrap(Builder(builder: widget.flyoutBuilder)),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class FlyoutContent extends StatelessWidget {
  const FlyoutContent({
    super.key,
    required this.title,
    required this.actions,
    this.content,
  });

  final String title;

  final Widget? content;

  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final content = this.content;
    final titleAndContent = <Widget>[
      Text(
        title,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
      ),
      ?content,
    ];
    final actionsRow = Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [const Spacer(), ...actions],
    );
    Widget buildPanel(Widget child) {
      return IntrinsicWidth(
        child: BlurEffect(
          borderRadius: BorderRadius.circular(8),
          child: Material(
            borderRadius: BorderRadius.circular(8),
            type: MaterialType.card,
            color: context.colorScheme.surface.toOpacity(0.82),
            child: Container(
              constraints: BoxConstraints(
                minWidth: math.min(
                  minFlyoutWidth,
                  _flyoutContentMaxWidth(MediaQuery.of(context)),
                ),
                maxWidth: _flyoutContentMaxWidth(MediaQuery.of(context)),
              ),
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: context.brightness == ui.Brightness.dark
                    ? Border.all(color: context.colorScheme.outlineVariant)
                    : null,
              ),
              child: child,
            ),
          ).paddingAll(4),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final actionHeight = math.max(
          48.0,
          MediaQuery.textScalerOf(context).scale(20) + 16,
        );
        // The column is inset by the 16-dp container padding and 4-dp outer
        // padding, so compare the action row plus gap against the full region.
        final minimumChromeHeight = actionHeight + 12 + 24;
        final needsWholePanelScroll =
            constraints.hasBoundedHeight &&
            constraints.maxHeight <= minimumChromeHeight;
        if (needsWholePanelScroll) {
          return SingleChildScrollView(
            child: buildPanel(
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ...titleAndContent,
                  const SizedBox(height: 12),
                  actionsRow,
                ],
              ),
            ),
          );
        }
        return buildPanel(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Title and optional content share the flexible scroll area so
              // short keyboard-free regions scroll the title instead of
              // overflowing the anchored action row.
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: titleAndContent,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              actionsRow,
            ],
          ),
        );
      },
    );
  }
}
