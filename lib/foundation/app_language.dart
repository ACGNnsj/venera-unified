import 'dart:ui';

import 'preferences.dart';

/// Keep persisted choices, Flutter locales and translation identifiers together.
enum AppLanguage {
  simplifiedChinese('zh-CN', '简体中文', Locale('zh', 'CN'), 'zh_CN'),
  traditionalChinese('zh-TW', '繁體中文', Locale('zh', 'TW'), 'zh_TW'),
  english('en-US', 'English', Locale('en'), 'en_US'),
  korean('ko-KR', '한국어', Locale('ko', 'KR'), 'ko_KR');

  const AppLanguage(
    this.preference,
    this.label,
    this.locale,
    this.translationKey,
  );

  final String preference;
  final String label;
  final Locale locale;
  final String translationKey;

  /// Typed-store adapter used by this branch's GlobalPreferenceStore.
  static const choicePreference = ChoicePreference('language', 'system', [
    'system',
    'zh-CN',
    'zh-TW',
    'en-US',
    'ko-KR',
  ]);

  static final preferenceIds = List<String>.unmodifiable(
    choicePreference.choices,
  );

  static final options = Map<String, String>.unmodifiable({
    'system': 'System',
    for (final language in values) language.preference: language.label,
  });

  static final supportedLocales = List<Locale>.unmodifiable(
    values.map((language) => language.locale),
  );
}
