import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';

/// Native channel that also carries the screen capture lock.
const MethodChannel secureWindowChannel = MethodChannel(
  'venera/method_channel',
);

/// Applies the persisted screen capture lock to the native window.
///
/// Android implements it with `FLAG_SECURE`, which blocks screenshots and
/// blanks the recents thumbnail. Other platforms have no equivalent, so the
/// call is skipped instead of failing.
Future<void> applySecureWindow({
  MethodChannel channel = secureWindowChannel,
  bool Function()? isAndroid,
  bool? enabled,
}) async {
  final android = (isAndroid ?? (() => Platform.isAndroid))();
  if (!android) {
    return;
  }
  final value =
      enabled ??
      GlobalPreferenceStore(appdata.settings).read(AppPreferences.secureWindow);
  try {
    await channel.invokeMethod<void>('setSecureWindow', {'set': value});
  } on MissingPluginException {
    // No native handler (tests, desktop): nothing to lock.
  } on PlatformException catch (e) {
    debugPrint('Failed to apply the secure window flag: $e');
  }
}
