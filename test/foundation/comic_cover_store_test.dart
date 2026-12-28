import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/comic_cover.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/comic_cover_store.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';

final _validPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAA'
  'DUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
);

final _validBmp = base64Decode(
  'Qk06AAAAAAAAADYAAAAoAAAAAQAAAAEAAAABABgAAAAAAAQA'
  'AAATCwAAEwsAAAAAAAAAAAAAAAD/AA==',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dataDir;
  late dynamic originalCovers;

  setUp(() async {
    dataDir = Directory.systemTemp.createTempSync('venera-custom-covers-');
    App.dataPath = dataDir.path;
    originalCovers = appdata.settings[ComicCoverStore.settingsKey];
    appdata.settings[ComicCoverStore.settingsKey] = <String, dynamic>{};
    await appdata.init();
  });

  tearDown(() async {
    appdata.settings[ComicCoverStore.settingsKey] = originalCovers;
    await appdata.saveData(false);
    if (dataDir.existsSync()) {
      dataDir.deleteSync(recursive: true);
    }
  });

  group('ComicCoverStore', () {
    test('stores valid PNG bytes and resolves fileForComic', () async {
      final before = ComicCoverStore.changes.value;
      await ComicCoverStore.setBytes('demo_source', 'comic-1', _validPng);

      final ref = ComicCoverStore.reference('demo_source', 'comic-1');
      expect(ref, isNotNull);
      expect(ref, startsWith(ComicCoverStore.localCoverScheme));
      expect(ref, endsWith('.png'));
      expect(ComicCoverStore.changes.value, greaterThan(before));

      final file = ComicCoverStore.fileForComic('demo_source', 'comic-1');
      expect(file, isNotNull);
      expect(file!.existsSync(), isTrue);
      expect(file.readAsBytesSync(), equals(_validPng));
    });

    test('converts BMP bytes to PNG before saving', () async {
      await ComicCoverStore.setBytes('demo_source', 'comic-bmp', _validBmp);

      final ref = ComicCoverStore.reference('demo_source', 'comic-bmp');
      expect(ref, isNotNull);
      expect(ref, endsWith('.png'));

      final file = ComicCoverStore.fileForComic('demo_source', 'comic-bmp');
      expect(file, isNotNull);
      final saved = file!.readAsBytesSync();
      expect(saved.take(4), equals([0x89, 0x50, 0x4E, 0x47]));
    });

    test('rejects empty or corrupt bytes without replacing cover', () async {
      await ComicCoverStore.setBytes('demo_source', 'comic-2', _validPng);
      final existingRef = ComicCoverStore.reference('demo_source', 'comic-2');
      final before = ComicCoverStore.changes.value;

      await expectLater(
        ComicCoverStore.setBytes('demo_source', 'comic-2', Uint8List(0)),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        ComicCoverStore.setBytes(
          'demo_source',
          'comic-2',
          Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
        ),
        throwsA(anything),
      );

      expect(
        ComicCoverStore.reference('demo_source', 'comic-2'),
        equals(existingRef),
      );
      expect(ComicCoverStore.changes.value, equals(before));
    });

    test('resolves Unknown:<intKey> source keys in both directions', () async {
      const sourceKey = 'my_custom_source';
      final unknownKey = 'Unknown:${ComicType.fromKey(sourceKey).value}';

      await ComicCoverStore.setBytes(sourceKey, 'comic-3', _validPng);
      final ref = ComicCoverStore.reference(sourceKey, 'comic-3');
      expect(ComicCoverStore.reference(unknownKey, 'comic-3'), equals(ref));

      await ComicCoverStore.reset(unknownKey, 'comic-3');
      expect(ComicCoverStore.reference(sourceKey, 'comic-3'), isNull);
    });

    test('reset removes reference and deletes unreferenced file', () async {
      await ComicCoverStore.setBytes('demo_source', 'comic-4', _validPng);
      final file = ComicCoverStore.fileForComic('demo_source', 'comic-4')!;
      expect(file.existsSync(), isTrue);

      await ComicCoverStore.reset('demo_source', 'comic-4');
      expect(ComicCoverStore.reference('demo_source', 'comic-4'), isNull);
      expect(ComicCoverStore.fileForComic('demo_source', 'comic-4'), isNull);
      expect(file.existsSync(), isFalse);
    });

    test('replacing a cover deletes the previous unreferenced file', () async {
      await ComicCoverStore.setBytes('demo_source', 'comic-5', _validPng);
      final firstFile = ComicCoverStore.fileForComic('demo_source', 'comic-5')!;
      expect(firstFile.existsSync(), isTrue);

      await ComicCoverStore.setBytes('demo_source', 'comic-5', _validPng);
      final secondFile = ComicCoverStore.fileForComic(
        'demo_source',
        'comic-5',
      )!;
      expect(secondFile.path, isNot(equals(firstFile.path)));
      expect(secondFile.existsSync(), isTrue);
      expect(firstFile.existsSync(), isFalse);
    });

    test('referencedFileNames filters malformed or traversal refs', () {
      final names = ComicCoverStore.referencedFileNames({
        ComicCoverStore.settingsKey: {
          'src_a': {
            'c1': 'collection://valid-1.png',
            'c2': 'collection://../escape.png',
            'c3': 'collection://bad.exe',
            'c4': 'https://example.com/a.jpg',
          },
          'src_b': {'c5': 'collection://valid_2.avif'},
        },
      });
      expect(names, equals({'valid-1.png', 'valid_2.avif'}));
      expect(ComicCoverStore.referencedFileNames(null), isEmpty);
    });
  });

  group('ComicCoverImage custom cover integration', () {
    testWidgets('updates live when custom cover is set and reset', (
      tester,
    ) async {
      final originalProvider = MemoryImage(_validPng);
      ImageProvider? rendered;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ComicCoverImage(
            sourceKey: 'demo_source',
            id: 'widget-comic',
            url: 'https://example.com/cover.jpg',
            image: originalProvider,
            enabled: false,
            builder: (image) {
              rendered = image;
              return const SizedBox.square(dimension: 40);
            },
          ),
        ),
      );
      expect(rendered, same(originalProvider));

      await tester.runAsync(
        () => ComicCoverStore.setBytes(
          'demo_source',
          'widget-comic',
          _validPng,
        ),
      );
      await tester.pump();

      expect(rendered, isA<CachedImageProvider>());
      final customUrl = (rendered! as CachedImageProvider).url;
      expect(customUrl, startsWith('file://'));

      await tester.runAsync(
        () => ComicCoverStore.reset('demo_source', 'widget-comic'),
      );
      await tester.pump();

      expect(rendered, same(originalProvider));
    });
  });
}
