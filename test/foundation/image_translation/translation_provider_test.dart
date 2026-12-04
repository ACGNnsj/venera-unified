import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/image_translation/translation_types.dart';

LlmProvider? provider(String kind, String name) => LlmProvider.fromJson({
  'id': 'provider-1',
  'name': name,
  'url': 'https://example.com/v1',
  'key': 'secret',
  'model': 'model',
  'kind': kind,
});

void main() {
  group('LlmProvider legacy public free names', () {
    test('migrates the three legacy Google Translate defaults', () {
      expect(
        provider('public', 'Google Translate (no key)')!.name,
        'Public free (no setup)',
      );
      expect(provider('public', '谷歌翻译（免 Key）')!.name, '公共免费（免配置）');
      expect(provider('public', '谷歌翻譯（免 Key）')!.name, '公共免費（免設定）');
    });

    test('keeps the current public free names untouched', () {
      expect(
        provider('public', 'Public free (no setup)')!.name,
        'Public free (no setup)',
      );
      expect(provider('public', '公共免费（免配置）')!.name, '公共免费（免配置）');
      expect(provider('public', '公共免費（免設定）')!.name, '公共免費（免設定）');
    });

    test('keeps custom names untouched', () {
      expect(provider('public', '我的谷歌翻译（免 Key）')!.name, '我的谷歌翻译（免 Key）');
      expect(provider('public', 'My translator')!.name, 'My translator');
    });

    test('only migrates public free providers', () {
      expect(
        provider('openai', 'Google Translate (no key)')!.name,
        'Google Translate (no key)',
      );
      expect(provider('script', '谷歌翻译（免 Key）')!.name, '谷歌翻译（免 Key）');
    });

    test('keeps the other fields while migrating the name', () {
      final migrated = provider('public', 'Google Translate (no key)')!;
      expect(migrated.id, 'provider-1');
      expect(migrated.url, 'https://example.com/v1');
      expect(migrated.key, 'secret');
      expect(migrated.model, 'model');
      expect(migrated.kind, LlmProviderKind.publicFree);
    });
  });
}
