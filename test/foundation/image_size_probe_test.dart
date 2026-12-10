import 'dart:typed_data';

import 'package:flutter/material.dart' show Size;
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/image_size_probe.dart';

void main() {
  group('ImageSizeProbe.parseImageSize', () {
    test('PNG IHDR', () {
      final b = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // signature
        0, 0, 0, 13, // IHDR length
        0x49, 0x48, 0x44, 0x52, // 'IHDR'
        0, 0, 0x03, 0x20, // width 800
        0, 0, 0x04, 0xB0, // height 1200
      ]);
      expect(ImageSizeProbe.parseImageSize(b), const Size(800, 1200));
    });

    test('GIF logical screen', () {
      final b = Uint8List.fromList(
        'GIF89a'.codeUnits + [0x2C, 0x01, 0x90, 0x01], // 300 x 400 LE
      );
      expect(ImageSizeProbe.parseImageSize(b), const Size(300, 400));
    });

    test('WebP VP8X', () {
      final b = Uint8List(30);
      b.setAll(0, 'RIFF'.codeUnits);
      b.setAll(8, 'WEBP'.codeUnits);
      b.setAll(12, 'VP8X'.codeUnits);
      // width-1 = 639 (0x027F LE24), height-1 = 479 (0x01DF LE24)
      b[24] = 0x7F;
      b[25] = 0x02;
      b[26] = 0x00;
      b[27] = 0xDF;
      b[28] = 0x01;
      b[29] = 0x00;
      expect(ImageSizeProbe.parseImageSize(b), const Size(640, 480));
    });

    test('JPEG SOF0 after APP0', () {
      final b = Uint8List.fromList([
        0xFF, 0xD8, // SOI
        0xFF, 0xE0, 0x00, 0x10, // APP0, len 16
        ...List.filled(14, 0),
        0xFF, 0xC0, 0x00, 0x11, // SOF0, len 17
        0x08, // precision
        0x04, 0xB0, // height 1200 BE
        0x03, 0x20, // width 800 BE
      ]);
      expect(ImageSizeProbe.parseImageSize(b), const Size(800, 1200));
    });

    test('unknown and short inputs return null', () {
      expect(
        ImageSizeProbe.parseImageSize(Uint8List.fromList([1, 2, 3])),
        isNull,
      );
      expect(
        ImageSizeProbe.parseImageSize(
          Uint8List.fromList(List.filled(32, 0x41)),
        ),
        isNull,
      );
    });
  });

  group('ImageSizeProbe.probe local file', () {
    test('missing file returns null, does not throw', () async {
      expect(
        await ImageSizeProbe.probe(
          'file:///nonexistent/definitely-missing.png',
        ),
        isNull,
      );
    });

    test('non-url scheme returns null', () async {
      expect(await ImageSizeProbe.probe('data:image/png;base64,AAAA'), isNull);
    });
  });
}
