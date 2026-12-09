import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/content_guard.dart';

void main() {
  ContentGuard guard(Map<String, Object?> settings) =>
      ContentGuard.fromMap(settings);

  test('levels parse only explicit saved values and keep readable labels', () {
    expect(ContentLevel.parse('safe'), ContentLevel.safe);
    expect(ContentLevel.parse('MIXED'), ContentLevel.mixed);
    expect(ContentLevel.parse('nsfw'), ContentLevel.nsfw);
    for (final raw in [null, 1, true, '', 'adult', [], {}]) {
      expect(ContentLevel.parse(raw), isNull, reason: '$raw');
    }
    expect(ContentLevel.safe.label, 'Safe');
    expect(ContentLevel.mixed.label, 'Mixed');
    expect(ContentLevel.nsfw.label, 'Adult');
    expect(ContentLevel.safe.shouldMask, isFalse);
    expect(ContentLevel.mixed.shouldMask, isTrue);
    expect(ContentLevel.nsfw.shouldMask, isTrue);
  });

  test('mask strength defaults to off for missing or unknown values', () {
    expect(ContentMaskStrength.parse(null), ContentMaskStrength.off);
    expect(ContentMaskStrength.parse('blur'), ContentMaskStrength.blur);
    expect(ContentMaskStrength.parse('HIDE'), ContentMaskStrength.hide);
    for (final raw in [1, true, '', 'reveal', [], {}]) {
      expect(
        ContentMaskStrength.parse(raw),
        ContentMaskStrength.off,
        reason: '$raw',
      );
    }
  });

  test('unknown sources stay safe and only saved levels are masked', () {
    final off = guard({});
    expect(off.strength, ContentMaskStrength.off);
    expect(off.levelOf('unknown'), ContentLevel.safe);
    expect(off.shouldMask('unknown'), isFalse);

    final settings = <String, Object?>{
      'contentMaskStrength': 'blur',
      'sourceContentLevels': <String, String>{'alpha': 'nsfw', 'beta': 'mixed'},
    };
    final blur = guard(settings);
    expect(blur.strength, ContentMaskStrength.blur);
    expect(blur.levelOf('alpha'), ContentLevel.nsfw);
    expect(blur.shouldMask('alpha'), isTrue);
    expect(blur.shouldMask('beta'), isTrue);
    expect(blur.shouldMask('gamma'), isFalse);

    settings['contentMaskStrength'] = 'hide';
    expect(guard(settings).strength, ContentMaskStrength.hide);
    expect(guard(settings).shouldMask('alpha'), isTrue);

    settings['contentMaskStrength'] = 'off';
    expect(guard(settings).shouldMask('alpha'), isFalse);
  });
}
