import 'package:flutter/material.dart';

extension SliderOverlay on Slider {
  // Keep the indicator in the slider's semantics subtree during transitions.
  // Flutter 3.44+ can otherwise leave Windows hit testing a missing node.
  // ListTile must not measure the indicator's baseline before overlay layout.
  Widget withLocalOverlay() => IgnoreBaseline(
    child: Overlay.wrap(
      alwaysSizeToContent: true,
      clipBehavior: Clip.none,
      child: this,
    ),
  );
}
