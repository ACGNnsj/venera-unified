import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';

void main() {
  group('KeywordRuleAction storage', () {
    test('defaults to hide and keeps the old two-part options', () {
      final rule = KeywordRule.read('x', 'contains:insensitive');

      expect(rule.action, KeywordRuleAction.hide);
      expect(rule.storageOptions, 'contains:insensitive');
    });

    test('round-trips a blur action', () {
      final rule = KeywordRule('x', action: KeywordRuleAction.blur);

      expect(rule.storageOptions, 'contains:insensitive:blur');
      expect(
        KeywordRule.read('x', rule.storageOptions).action,
        KeywordRuleAction.blur,
      );
    });

    test('falls back to legacy when the action is unknown', () {
      expect(
        KeywordRule.read('x', 'contains:insensitive:shout').isLegacy,
        isTrue,
      );
    });
  });

  group('matching actions', () {
    test('hide and blur rules both match the same comic', () {
      for (final action in KeywordRuleAction.values) {
        final filter = KeywordFilter.rules([
          KeywordRule('blocked', action: action),
        ]);
        final match = filter.comicMatch(
          title: 'blocked',
          description: '',
          comicId: 'demo@1',
        );
        expect(match?.rule.action, action);
      }
    });
  });
}
