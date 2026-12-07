import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/file_type.dart';

const _htmlErrorPage = [
  0x3c,
  0x21,
  0x44,
  0x4f,
  0x43,
  0x54,
  0x59,
  0x50,
  0x45,
  0x20,
  0x68,
  0x74,
  0x6d,
  0x6c,
  0x3e,
  0x3c,
  0x2f,
  0x68,
  0x74,
  0x6d,
  0x6c,
  0x3e,
];

const _jsonErrorPage = [
  0x7b,
  0x22,
  0x65,
  0x72,
  0x72,
  0x6f,
  0x72,
  0x22,
  0x3a,
  0x22,
  0x6e,
  0x6f,
  0x74,
  0x20,
  0x66,
  0x6f,
  0x75,
  0x6e,
  0x64,
  0x22,
  0x7d,
];

const _pngBytes = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

const _jpegBytes = [0xff, 0xd8, 0xff, 0xe0];

void main() {
  test('uses an image URL extension when the response header is unknown', () {
    final type = detectFileType(const [1, 2, 3], fallbackExtension: '.jpg');

    expect(type.ext, '.jpg');
    expect(type.mime, 'image/jpeg');
  });

  test('does not use a non-image URL extension as an image fallback', () {
    final type = detectFileType(const [1, 2, 3], fallbackExtension: '.html');

    expect(type.ext, '.');
    expect(type.mime, 'application/octet-stream');
  });

  test('an HTML error page never passes as an image', () {
    final type = detectFileType(_htmlErrorPage, fallbackExtension: '.jpg');

    expect(type.mime, isNot('image/jpeg'), reason: 'actual mime: ${type.mime}');
    expect(type.ext, isNot('.jpg'));
  });

  test('a JSON error page never passes as an image', () {
    final type = detectFileType(_jsonErrorPage, fallbackExtension: '.jpg');

    expect(type.mime, isNot('image/jpeg'), reason: 'actual mime: ${type.mime}');
    expect(type.ext, isNot('.jpg'));
  });

  test('an empty payload never passes as an image', () {
    final type = detectFileType(const [], fallbackExtension: '.jpg');

    expect(type.mime, isNot('image/jpeg'), reason: 'actual mime: ${type.mime}');
    expect(type.ext, isNot('.jpg'));
  });

  test('only a real image magic number is conclusive', () {
    expect(hasImageMagicNumber(_pngBytes), isTrue);
    expect(hasImageMagicNumber(_jpegBytes), isTrue);
    expect(hasImageMagicNumber(_htmlErrorPage), isFalse);
    expect(hasImageMagicNumber(const [1, 2, 3]), isFalse);
    expect(hasImageMagicNumber(const []), isFalse);
  });
}
