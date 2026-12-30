import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final previousLanguage = appdata.settings['language'];
  setUpAll(AppTranslation.init);
  tearDown(() => appdata.settings['language'] = previousLanguage);

  final translations = Map<String, dynamic>.from(
    jsonDecode(File('assets/translation.json').readAsStringSync()),
  );

  test('all literal translation keys used by Dart code are defined', () {
    // A literal may be split from its .tl suffix across lines (the formatter
    // does that for long strings), so the gap between the closing quote and
    // the suffix is whitespace, not nothing. Triple-quoted strings are
    // removed first because they would otherwise capture a quote pair.
    final literalPattern = RegExp(
      r'''(["'])((?:(?!\1)[^\\]|\\.)*)\1\s*\.(?:tl|tlParams)\b''',
    );
    final tripleQuoted = RegExp(r'''\'\'\'[\s\S]*?\'\'\'|"""[:\s\S]*?"""''');
    final keys = <String>{};
    final sourceFiles = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

    for (final file in sourceFiles) {
      final source = file.readAsStringSync().replaceAll(tripleQuoted, "''");
      for (final match in literalPattern.allMatches(source)) {
        keys.add(match.group(2)!);
      }
    }

    final localeMaps = {
      for (final entry in translations.entries)
        entry.key: Map<String, dynamic>.from(entry.value as Map),
    };
    for (final entry in localeMaps.entries) {
      final missing = <String>[];
      for (final key in keys) {
        if (!entry.value.containsKey(key)) {
          missing.add(key);
        }
      }
      missing.sort();
      expect(
        missing,
        isEmpty,
        reason: '${entry.key} is missing translations:\n${missing.join('\n')}',
      );
    }
  });

  test('bundled dictionaries cover all non-English registered languages', () {
    expect(AppTranslation.translations.keys.toSet(), {
      'zh_CN',
      'zh_TW',
      'ko_KR',
    });
  });

  test('switching languages translates confirmation and preserves fallback', () {
    const confirmation =
        'Local changes will be overwritten by the downloaded backup. Continue?';
    for (final (language, expected) in [
      ('zh-CN', '下载备份会覆盖本地修改，是否继续？'),
      ('zh-TW', '下載備份會覆寫本機修改，是否繼續？'),
      ('ko-KR', '다운로드한 백업이 로컬 변경 사항을 덮어씁니다. 계속하시겠습니까?'),
      ('en-US', confirmation),
      ('zh-CN', '下载备份会覆盖本地修改，是否继续？'),
    ]) {
      appdata.settings['language'] = language;
      expect(confirmation.tl, expected);
      expect('An unknown translation key'.tl, 'An unknown translation key');
    }
  });

  test('parameters replace complete tokens and preserve unknown tokens', () {
    expect(
      '@a and @amount: @a / @unknown'.tlParams({'a': '@amount', 'amount': 10}),
      '@amount and 10: @amount / @unknown',
    );
    for (final language in ['zh-CN', 'zh-TW', 'en-US', 'ko-KR']) {
      appdata.settings['language'] = language;
      expect('Page @page'.tlParams({'page': 12}), isNot(contains('@page')));
      expect('Page @page'.tlParams({'page': 12}), contains('12'));
    }
  });

  test('translation keys are language-neutral', () {
    final cjk = RegExp(r'[\u4e00-\u9fff]');
    final keys = Map<String, dynamic>.from(translations.values.first as Map);
    for (final key in keys.keys) {
      expect(
        cjk.hasMatch(key),
        isFalse,
        reason: 'invalid translation key: $key',
      );
    }
  });
}
