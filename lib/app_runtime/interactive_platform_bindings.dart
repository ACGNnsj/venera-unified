import 'dart:async';

import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/window_placement_tracker.dart';
import 'package:venera_unified/foundation/window_hotkey_controller.dart';
import 'package:venera_unified/routing/app_links.dart';
import 'package:venera_unified/routing/clipboard_app_link.dart';
import 'package:venera_unified/routing/handle_text_share.dart';

import 'interactive_bindings.dart';
import 'windows_heartbeat.dart';
import 'android_downloads.dart';

/// Assemble UI event handlers at the interactive application boundary.
InteractiveBindings createPlatformInteractiveBindings({
  WindowPlacementTracker? placement,
  WindowHotkeyController? windowHotkey,
}) {
  final heartbeat = WindowsHeartbeat();
  final local = LocalManager.current;
  final downloads = App.isAndroid && local != null
      ? AndroidDownloads(manager: local)
      : null;
  final clipboardLinks = App.isAndroid
      ? const ClipboardAppLinkObserver()
      : null;
  return InteractiveBindings(
    android: App.isAndroid,
    windows: App.isWindows,
    appLinks: App.isAndroid || App.isOhos || App.isIOS || App.isMacOS,
    links: createAppLinkSubscription,
    shares: createTextShareSubscription,
    heartbeat: heartbeat.send,
    closeHeartbeat: heartbeat.close,
    placement: placement,
    windowHotkey: windowHotkey,
    startDownloads: downloads?.start,
    closeDownloads: downloads?.close,
    startClipboardLinks: clipboardLinks == null
        ? null
        : () {
            clipboardLinks.attach();
            unawaited(checkClipboardForAppLink());
          },
    closeClipboardLinks: clipboardLinks == null
        ? null
        : () async {
            clipboardLinks.detach();
          },
  );
}
