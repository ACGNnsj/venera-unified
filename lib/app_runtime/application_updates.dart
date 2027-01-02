import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_profile.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_update_reminder.dart';
import 'package:venera_unified/foundation/application_update_service.dart';
import 'package:venera_unified/foundation/startup_update_check.dart';
import 'package:venera_unified/network/app_dio.dart';
import 'package:venera_unified/network/request_scope.dart';

ApplicationUpdateService createApplicationUpdates() => ApplicationUpdateService(
  // Public release metadata needs network preferences, not application cookies
  // or an interactive Cloudflare interceptor.
  createClient: () =>
      Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
            sendTimeout: const Duration(seconds: 30),
          ),
        )
        ..httpClientAdapter = RHttpAdapter(
          requestTimeout: const Duration(seconds: 30),
        ),
  currentVersion: () => App.version,
  enabled: AppProfile.current.applicationUpdatesEnabled,
  forHarmonyOS: App.isHarmonyOS,
  forAndroidTv: AppProfile.current.isTv,
  reminder: ApplicationUpdateReminder(
    enabled: () =>
        GlobalPreferenceStore(appdata.settings)
            .read(AppPreferences.checkUpdateOnStart),
    readDate: () {
      final value = appdata.implicitData['lastApplicationUpdateReminderDate'];
      return value is String ? value : null;
    },
    writeDate: (date) => appdata.updateImplicit((data) {
      data['lastApplicationUpdateReminderDate'] = date;
    }),
  ),
);

StartupUpdateCheck createStartupUpdateCheck({
  required SourceUpdateService sources,
  required Future<void> Function(RequestScope) checkApplication,
}) => StartupUpdateCheck(
  reserveCheck: () async {
    final now = DateTime.now().millisecondsSinceEpoch;
    const interval = 24 * 60 * 60 * 1000;
    final last = appdata.implicitData['lastCheckUpdate'] ?? 0;
    if (now - last < interval) return false;
    return appdata.updateImplicit((data) {
      final latest = data['lastCheckUpdate'] ?? 0;
      if (now - latest < interval) return false;
      data['lastCheckUpdate'] = now;
      return true;
    });
  },
  checkSources: () async {
    await sources.checkUpdates();
  },
  applicationCheckEnabled: () =>
      GlobalPreferenceStore(appdata.settings)
          .read(AppPreferences.checkUpdateOnStart),
  checkApplication: checkApplication,
);
