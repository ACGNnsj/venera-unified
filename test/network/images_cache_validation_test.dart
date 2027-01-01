import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/network/images.dart';

void main() {
  test('isCachedReaderImage accepts PNG, JPEG, BMP, and WBMP payloads', () {
    final png = Uint8List.fromList([
      0x89,
      0x50,
      0x4e,
      0x47,
      0x0d,
      0x0a,
      0x1a,
      0x0a,
      0x00,
    ]);
    final jpeg = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10]);
    final bmp = Uint8List(26)
      ..[0] = 0x42
      ..[1] = 0x4d;
    final wbmp = Uint8List.fromList([0x00, 0x00, 0x01, 0x01, 0x00]);

    expect(isCachedReaderImage(png), isTrue);
    expect(isCachedReaderImage(jpeg), isTrue);
    expect(isCachedReaderImage(bmp), isTrue);
    expect(isCachedReaderImage(wbmp), isTrue);
  });

  test('isCachedReaderImage rejects empty or non-image cached payloads', () {
    expect(isCachedReaderImage(Uint8List(0)), isFalse);
    expect(
      isCachedReaderImage(Uint8List.fromList(utf8.encode('<html>502</html>'))),
      isFalse,
    );
    expect(
      isCachedReaderImage(Uint8List.fromList(utf8.encode('{"error":true}'))),
      isFalse,
    );
    // Reject zero-prefixed binary headers (e.g. MP4 ftyp box) and truncated WBMP.
    expect(
      isCachedReaderImage(
        Uint8List.fromList([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70]),
      ),
      isFalse,
    );
    expect(
      isCachedReaderImage(Uint8List.fromList([0x00, 0x00, 0x08, 0x08, 0x00])),
      isFalse,
    );
  });
}
