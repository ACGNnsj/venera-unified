import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/image.dart';

void main() {
  test('converts the layout width to device pixels', () {
    expect(coverCacheWidth(logicalWidth: 100, devicePixelRatio: 2), 200);
    expect(coverCacheWidth(logicalWidth: 98.5, devicePixelRatio: 3), 296);
  });

  test('caps the decode width', () {
    expect(coverCacheWidth(logicalWidth: 4000, devicePixelRatio: 3), 2048);
  });

  test('returns null for an unknown layout width', () {
    expect(
      coverCacheWidth(logicalWidth: double.infinity, devicePixelRatio: 2),
      isNull,
    );
    expect(coverCacheWidth(logicalWidth: 0, devicePixelRatio: 2), isNull);
  });
}
