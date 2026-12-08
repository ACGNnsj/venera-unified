/// Content grading built only from persisted user choices.
///
/// No source presets and no title/tag heuristics live here: callers supply the
/// source key and the grading comes from user settings.
library;

import 'appdata.dart';
import 'application_preferences.dart';

enum ContentLevel {
  safe,
  mixed,
  nsfw;

  static ContentLevel? parse(Object? value) {
    if (value is! String) return null;
    return switch (value.toLowerCase()) {
      'safe' => ContentLevel.safe,
      'mixed' => ContentLevel.mixed,
      'nsfw' => ContentLevel.nsfw,
      _ => null,
    };
  }

  bool get shouldMask => this != ContentLevel.safe;

  String get label => switch (this) {
    ContentLevel.safe => 'Safe',
    ContentLevel.mixed => 'Mixed',
    ContentLevel.nsfw => 'Adult',
  };
}

enum ContentMaskStrength {
  off,
  blur,
  hide;

  static ContentMaskStrength parse(Object? value) {
    if (value is String) {
      return switch (value.toLowerCase()) {
        'blur' => ContentMaskStrength.blur,
        'hide' => ContentMaskStrength.hide,
        _ => ContentMaskStrength.off,
      };
    }
    return ContentMaskStrength.off;
  }
}

class ContentGuard {
  ContentGuard() : _read = _readSetting;

  ContentGuard.fromMap(Map<String, Object?> values)
    : _read = _mapReader(values);

  static Object? _readSetting(String key) => appdata.settings[key];

  static Object? Function(String key) _mapReader(Map<String, Object?> values) {
    return (key) => values[key];
  }

  final Object? Function(String key) _read;

  ContentMaskStrength get strength =>
      ContentMaskStrength.parse(_read(AppPreferences.contentMaskStrength.key));

  ContentLevel levelOf(String sourceKey) {
    final raw = _read(AppPreferences.sourceContentLevels.key);
    if (raw is Map) {
      return ContentLevel.parse(raw[sourceKey]) ?? ContentLevel.safe;
    }
    return ContentLevel.safe;
  }

  bool shouldMask(String sourceKey) =>
      strength != ContentMaskStrength.off && levelOf(sourceKey).shouldMask;
}
