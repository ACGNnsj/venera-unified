import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/image_translation/glossary_file.dart';
import 'package:venera_unified/foundation/image_translation/glossary_selection.dart';
import 'package:venera_unified/foundation/image_translation/translation_service.dart';

void main() {
  group('GlossaryFile', () {
    test('round-trips a json export', () {
      final text = GlossaryFile.encode(
        {'路飞': 'Luffy', '索隆': 'Zoro'},
        'json',
        sourceLang: 'ja',
        targetLang: 'zh',
      );
      final data = GlossaryFile.decode(utf8.encode(text), 'json');
      expect(data.terms, {'路飞': 'Luffy', '索隆': 'Zoro'});
      expect(data.sourceLang, 'ja');
      expect(data.targetLang, 'zh');
      expect(data.invalidEntries, isEmpty);
    });

    test('reads a flat json map and csv with a header', () {
      final flat = GlossaryFile.decode(utf8.encode('{"A": "B"}'), '.json');
      expect(flat.terms, {'A': 'B'});
      final csv = GlossaryFile.decode(
        utf8.encode('source,translation\nA,B\nD,E\n'),
        'csv',
      );
      expect(csv.terms, {'A': 'B', 'D': 'E'});
    });

    test('reads tab separated txt and rejects other formats', () {
      final txt = GlossaryFile.decode(utf8.encode('A\tB\nC=D\n'), 'txt');
      expect(txt.terms, {'A': 'B', 'C': 'D'});
      expect(
        () => GlossaryFile.decode(utf8.encode('A\tB'), 'pdf'),
        throwsFormatException,
      );
    });

    test('refuses conflicting duplicates and reports rejected rows', () {
      expect(
        () => GlossaryFile.decode(utf8.encode('A\tB\nA\tC\n'), 'txt'),
        throwsFormatException,
      );
      final long = 'x'.padRight(200, 'y');
      final data = GlossaryFile.decode(
        utf8.encode('A\tB\n$long\t$long\n'),
        'txt',
      );
      expect(data.terms, {'A': 'B'});
      expect(data.invalidEntries, hasLength(1));
    });

    test('refuses a file over the size cap', () {
      expect(
        () => GlossaryFile.decode(
          List<int>.filled(GlossaryFile.maxBytes + 1, 65),
          'txt',
        ),
        throwsFormatException,
      );
    });
  });

  group('GlossarySelection', () {
    test('keeps only terms on the page', () {
      final selected = GlossarySelection.select(
        {'路飞': 'Luffy', '飞': 'fly', '娜美': 'Nami'},
        ['路飞和娜美'],
      );
      // A single CJK character still matches inside a longer name; the longest
      // term is listed first so the model sees the specific one first.
      expect(selected.keys.toList(), ['路飞', '娜美', '飞']);
    });

    test('does not match a latin term inside a longer word', () {
      final selected = GlossarySelection.select({'an': 'one'}, ['banana']);
      expect(selected, isEmpty);
    });

    test('caps the selection', () {
      final glossary = {for (var i = 0; i < 200; i++) 'name$i': 'n$i'};
      final selected = GlossarySelection.select(glossary, [
        glossary.keys.join(' '),
      ]);
      expect(selected, hasLength(GlossarySelection.maxEntries));
    });
  });

  group('ImageTranslationService.importGlossary', () {
    late Directory root;
    setUp(() async {
      root = Directory.systemTemp.createTempSync('glossary-import-');
      App.dataPath = root.path;
      await appdata.init();
      appdata.implicitData.remove('imageTranslationComicGlossary');
      appdata.implicitData.remove('imageTranslationBlockedTerms');
    });
    tearDown(() async {
      // Drain the queued implicitData writes before removing the directory.
      await appdata.writeImplicitData();
      root.deleteSync(recursive: true);
    });

    test('merges without overwriting established terms', () {
      final service = ImageTranslationService.instance;
      service.setGlossaryEntry('cid', 'local', 'A', 'first');
      final added = service.importGlossary('cid', 'local', {
        'A': 'second',
        'B': 'other',
      });
      expect(added, 1);
      expect(service.glossaryOf('cid', 'local'), {'A': 'first', 'B': 'other'});
    });

    test('preferImported takes the file translation', () {
      final service = ImageTranslationService.instance;
      service.setGlossaryEntry('cid2', 'local', 'A', 'first');
      service.importGlossary('cid2', 'local', {
        'A': 'second',
      }, preferImported: true);
      expect(service.glossaryOf('cid2', 'local'), {'A': 'second'});
    });

    test('replace drops terms the file does not carry', () {
      final service = ImageTranslationService.instance;
      service.setGlossaryEntry('cid3', 'local', 'A', 'a');
      service.setGlossaryEntry('cid3', 'local', 'B', 'b');
      service.importGlossary('cid3', 'local', {'C': 'c'}, replace: true);
      expect(service.glossaryOf('cid3', 'local'), {'C': 'c'});
    });

    test('replace with only invalid terms keeps existing glossary', () {
      final service = ImageTranslationService.instance;
      service.setGlossaryEntry('cid4', 'local', 'A', 'a');
      final added = service.importGlossary('cid4', 'local', {
        '': '',
      }, replace: true);
      expect(added, 0);
      expect(service.glossaryOf('cid4', 'local'), {'A': 'a'});
    });
  });
}
