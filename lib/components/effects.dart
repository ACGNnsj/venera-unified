import 'package:venera_unified/foundation/animation_policy.dart';

import 'dart:ui' as ui;

import 'package:flutter/material.dart';

class BlurEffect extends StatelessWidget {
  final Widget child;

  final double blur;

  final BorderRadius? borderRadius;

  const BlurEffect({
    required this.child,
    this.borderRadius,
    this.blur = 15,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: borderRadius ?? BorderRadius.zero,
      child: BackdropFilter(
        // Keep the child subtree stable when the blur toggles; a disabled
        // filter skips the offscreen saveLayer pass instead of rebuilding
        // the whole ClipRRect -> BackdropFilter hierarchy.
        enabled: blur > 0 && !AnimationPolicy.disabledOf(context),
        filter: ui.ImageFilter.blur(
          sigmaX: blur,
          sigmaY: blur,
          tileMode: ui.TileMode.mirror,
        ),
        child: child,
      ),
    );
  }
}
