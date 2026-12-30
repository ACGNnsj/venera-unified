import 'dart:ui';

import 'app_language.dart';
import 'appdata.dart';
import 'global_preference_store.dart';

AppLanguage get appLanguage => resolveAppLanguage(
  GlobalPreferenceStore(appdata.settings).read(AppLanguage.choicePreference),
  PlatformDispatcher.instance.locales,
);

/// Resolve the current preference on every read, including after a settings change.
Locale get appLocale => appLanguage.locale;

Locale resolveAppLocale(String preference, List<Locale> systemLocales) =>
    resolveAppLanguage(preference, systemLocales).locale;

AppLanguage resolveAppLanguage(String preference, List<Locale> systemLocales) {
  final selected = switch (preference) {
    'zh-CN' => AppLanguage.simplifiedChinese,
    'zh-TW' => AppLanguage.traditionalChinese,
    'en-US' => AppLanguage.english,
    'ko-KR' => AppLanguage.korean,
    _ => null,
  };
  if (selected != null) return selected;

  for (final locale in systemLocales) {
    if (locale.languageCode == 'zh') {
      // Script takes priority over region: zh-Hans-US is simplified Chinese.
      // Older locale identifiers may only provide a region, such as zh-HK.
      final traditional = switch (locale.scriptCode) {
        'Hant' => true,
        'Hans' => false,
        _ => const ['TW', 'HK', 'MO'].contains(locale.countryCode),
      };
      return traditional
          ? AppLanguage.traditionalChinese
          : AppLanguage.simplifiedChinese;
    }
    if (locale.languageCode == 'ko') return AppLanguage.korean;
    if (locale.languageCode == 'en') return AppLanguage.english;
  }
  return AppLanguage.english;
}
