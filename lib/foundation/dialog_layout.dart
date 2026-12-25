import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_profile.dart';
import 'package:venera_unified/foundation/system_bar_insets.dart';

/// Outer horizontal/vertical margin for dialogs on phone layouts.
///
/// Material's default inset leaves only 232dp of content width on a
/// 360dp phone once the dialog's own content padding is removed.
const mobileDialogInsetPadding = EdgeInsets.symmetric(
  horizontal: 16,
  vertical: 24,
);

/// App-wide dialog theme: phones get the wider content area; desktop keeps
/// the Material defaults.
DialogThemeData? appDialogTheme() => App.isMobile
    ? const DialogThemeData(insetPadding: mobileDialogInsetPadding)
    : null;

const _materialDialogInsetPadding = EdgeInsets.symmetric(
  horizontal: 40,
  vertical: 24,
);

/// The inset an [AlertDialog] applies on the current platform.
///
/// Mobile widgets override [AlertDialog.insetPadding] with
/// [mobileDialogInsetPadding]. Desktop passes `null` so a configured dialog
/// theme, or Material's default, still applies. Sizing calculations that
/// mirror AlertDialog use this resolver to stay in sync with either path.
EdgeInsets effectiveDialogInsetPadding(BuildContext context) {
  if (App.isMobile) return mobileDialogInsetPadding;
  return DialogTheme.of(context).insetPadding ?? _materialDialogInsetPadding;
}

/// Raw window metrics for dialogs opened from a page.
///
/// `showDialog` captures the caller's [MediaQuery], and a `Scaffold` body
/// has already consumed the top padding, so page-level `MediaQuery.padding`
/// is not a reliable safe area for a dialog. Reading the [View] directly
/// keeps the status bar, cutouts and keyboard visible to the dialog.
///
/// Reading the ambient [MediaQuery] registers the caller as a dependent, so
/// it rebuilds when the keyboard, rotation or other metrics change. Platform
/// settings such as text scaling still come from that ambient data.
MediaQueryData dialogViewMetrics(BuildContext context) {
  final ambient = MediaQuery.of(context);
  final raw = MediaQueryData.fromView(View.of(context), platformData: ambient);
  return normalizeDialogViewMetrics(
    raw,
    restoreAndroidStatusBar: Platform.isAndroid && !AppProfile.current.isTv,
  );
}

/// Applies the app's Android status-bar fallback to raw window metrics.
///
/// The app root builder normalizes the ambient [MediaQuery] because Android
/// can report an oversized status-bar inset. Dialogs that read the raw view
/// need the same correction so their safe area and height bounds agree.
MediaQueryData normalizeDialogViewMetrics(
  MediaQueryData media, {
  required bool restoreAndroidStatusBar,
}) => restoreAndroidStatusBar ? restoreAndroidStatusBarInsets(media) : media;

/// Screen height left for dialog content after the keyboard and system
/// insets (status bar, gesture bar, cutouts).
///
/// Raw [MediaQueryData.padding] already excludes whatever the keyboard
/// covers, so the bottom gesture area is not subtracted twice.
double dialogSafeHeight(MediaQueryData media) => math.max(
  0.0,
  media.size.height - media.viewInsets.bottom - media.padding.vertical,
);

/// Inset padding that keeps a custom dialog clear of system UI.
///
/// Only for routes opened with `useSafeArea: false`: `showDialog` otherwise
/// wraps the dialog in a `SafeArea` that already reserves [media] padding.
/// Dialog also lifts itself by `viewInsets`, so only the safe-area `padding`
/// is added here.
EdgeInsets dialogSafeInsetPadding(MediaQueryData media, {double base = 16}) =>
    EdgeInsets.fromLTRB(
      base + media.padding.left,
      base + media.padding.top,
      base + media.padding.right,
      base + media.padding.bottom,
    );

/// Removes top, left and right system padding for a dialog's own chrome.
///
/// [dialogSafeInsetPadding] already reserved those insets outside the panel.
Widget removeDialogChromePadding({
  required BuildContext context,
  required Widget child,
}) => MediaQuery.removePadding(
  context: context,
  removeTop: true,
  removeLeft: true,
  removeRight: true,
  child: child,
);

/// Bounded size for a custom dialog panel: at most [maxWidth] wide and a
/// [heightFraction] of the keyboard-free safe height, optionally capped at
/// [cap]. The panel's own chrome (headers, footers) lives inside this bound,
/// so callers must not subtract it again here.
BoxConstraints dialogBounds(
  MediaQueryData media,
  double maxWidth,
  double heightFraction, {
  double? cap,
}) {
  final maxHeight = math.max(0.0, dialogSafeHeight(media) * heightFraction);
  return BoxConstraints(
    maxWidth: maxWidth,
    maxHeight: cap == null ? maxHeight : math.min(maxHeight, cap),
  );
}
