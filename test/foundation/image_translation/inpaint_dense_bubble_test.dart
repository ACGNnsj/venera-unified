import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/image_translation/inpaint.dart';
import 'package:venera_unified/foundation/image_translation/translation_types.dart';

RgbaImage _solidImage(int w, int h, int r, int g, int b) {
  final pixels = Uint8List(w * h * 4);
  for (var i = 0; i < pixels.length; i += 4) {
    pixels[i] = r;
    pixels[i + 1] = g;
    pixels[i + 2] = b;
    pixels[i + 3] = 255;
  }
  return RgbaImage(w, h, pixels);
}

void _fillRect(
  RgbaImage image,
  int left,
  int top,
  int right,
  int bottom,
  int r,
  int g,
  int b,
) {
  for (var y = top; y < bottom; y++) {
    for (var x = left; x < right; x++) {
      final i = (y * image.width + x) * 4;
      image.pixels[i] = r;
      image.pixels[i + 1] = g;
      image.pixels[i + 2] = b;
    }
  }
}

void main() {
  test('equal-luminance colored ink is masked and filled with paper color', () {
    // Green paper (0, 150, 0) ~ lum 88; red ink (255, 20, 0) ~ lum 88.
    final image = _solidImage(120, 80, 0, 150, 0);
    _fillRect(image, 30, 30, 44, 46, 255, 20, 0);
    _fillRect(image, 54, 30, 68, 46, 255, 20, 0);

    final rect = IntRect(24, 24, 76, 52);
    final mask = TextInpainter.computeMask(image, rect);
    expect(mask, isNotNull);
    expect(mask!.backgroundColor, 0x009600);

    TextInpainter.eraseWithMask(image, mask);
    final center = (36 * image.width + 36) * 4;
    expect(image.pixels[center], 0);
    expect(image.pixels[center + 1], 150);
    expect(image.pixels[center + 2], 0);
  });

  test('crossing line is protected while attached glyph is masked', () {
    final image = _solidImage(140, 80, 250, 250, 250);
    // Thin horizontal line spanning the full window.
    _fillRect(image, 0, 40, 140, 42, 15, 15, 15);
    // Thick glyph touching the line in the middle.
    _fillRect(image, 55, 26, 72, 54, 15, 15, 15);

    final mask = TextInpainter.computeMask(image, IntRect(25, 20, 115, 60));
    expect(mask, isNotNull);
    final m = mask!;
    // Line pixel away from glyph must stay protected (0).
    expect(m.mask[(40 - m.top) * m.rw + (30 - m.left)], 0);
    // Glyph pixel away from the line trace must be masked (1).
    expect(m.mask[(28 - m.top) * m.rw + (62 - m.left)], 1);
  });

  test('pigment separation protects contrasting line from dilation', () {
    final image = _solidImage(140, 80, 250, 250, 250);
    // Red glyph on white paper crossed by a 2px black horizontal line.
    _fillRect(image, 55, 26, 75, 54, 200, 20, 20);
    _fillRect(image, 0, 40, 140, 42, 15, 15, 15);

    final mask = TextInpainter.computeMask(image, IntRect(25, 20, 115, 60));
    expect(mask, isNotNull);
    final m = mask!;
    // Black line crossing through the red glyph must stay unmasked (0).
    expect(m.mask[(40 - m.top) * m.rw + (64 - m.left)], 0);
    expect(m.mask[(41 - m.top) * m.rw + (64 - m.left)], 0);
    // Red glyph pixels above and below the line must be masked (1).
    expect(m.mask[(30 - m.top) * m.rw + (64 - m.left)], 1);
    expect(m.mask[(50 - m.top) * m.rw + (64 - m.left)], 1);
  });

  test('pigment separation allows dilation over antialiased glyph edges', () {
    final image = _solidImage(140, 80, 250, 250, 250);
    _fillRect(image, 55, 26, 75, 54, 200, 20, 20);
    // 1px antialiased red-tinted edge adjacent to the glyph.
    _fillRect(image, 54, 26, 55, 54, 210, 66, 66);
    _fillRect(image, 0, 40, 140, 42, 15, 15, 15);

    final mask = TextInpainter.computeMask(image, IntRect(25, 20, 115, 60));
    expect(mask, isNotNull);
    final m = mask!;
    // Crossing black line stays protected.
    expect(m.mask[(40 - m.top) * m.rw + (64 - m.left)], 0);
    // Antialiased glyph edge above/below the line is still erased by dilation.
    expect(m.mask[(30 - m.top) * m.rw + (54 - m.left)], 1);
    expect(m.mask[(50 - m.top) * m.rw + (54 - m.left)], 1);
  });

  test('corner glyph touching adjacent edges is still masked', () {
    final image = _solidImage(120, 80, 255, 255, 255);
    _fillRect(image, 0, 0, 14, 20, 15, 15, 15);
    _fillRect(image, 28, 10, 40, 30, 15, 15, 15);

    final mask = TextInpainter.computeMask(image, IntRect(0, 0, 50, 40));
    expect(mask, isNotNull);
    final m = mask!;
    expect(m.mask[(10 - m.top) * m.rw + (7 - m.left)], 1);
  });

  test('transparent paper preserves alpha during erase', () {
    final pixels = Uint8List(120 * 80 * 4); // transparent black (0,0,0,0)
    final image = RgbaImage(120, 80, pixels);
    _fillRect(image, 30, 30, 44, 46, 255, 255, 255);
    _fillRect(image, 54, 30, 68, 46, 255, 255, 255);

    final rect = IntRect(24, 24, 76, 52);
    final mask = TextInpainter.computeMask(image, rect);
    expect(mask, isNotNull);
    expect(mask!.backgroundColor, isNull);
    TextInpainter.eraseWithMask(image, mask);
    final p = (36 * 120 + 36) * 4;
    expect(image.pixels[p + 3], 0);
  });

  test('dense adjacent columns exclude neighbor ink from sampling ring', () {
    // Textured interior paper so interior-dominant-paper rescue does not hide
    // the ring check; alternating stripes on neighbors sit directly on col1's
    // padded sampling ring (x=23 and x=62).
    final image = _solidImage(120, 120, 235, 235, 235);
    for (var y = 0; y < 120; y++) {
      for (var x = 0; x < 120; x++) {
        if ((x + y) % 2 == 0) {
          final i = (y * 120 + x) * 4;
          image.pixels[i] = 212;
          image.pixels[i + 1] = 212;
          image.pixels[i + 2] = 212;
        }
      }
    }
    final col1 = IntRect(30, 20, 56, 100);
    final leftNeighbor = IntRect(12, 20, 28, 100);
    final rightNeighbor = IntRect(58, 20, 74, 100);
    for (var y = 16; y < 104; y += 4) {
      _fillRect(image, 20, y, 28, y + 2, 15, 15, 15);
      _fillRect(image, 58, y, 66, y + 2, 15, 15, 15);
    }
    _fillRect(image, 36, 30, 50, 44, 15, 15, 15);
    _fillRect(image, 36, 56, 50, 70, 15, 15, 15);

    final withoutNeighbors = TextInpainter.computeMask(
      image,
      col1,
      flatFill: true,
    );
    final withNeighbors = TextInpainter.computeMask(
      image,
      col1,
      flatFill: true,
      textRegions: [col1, leftNeighbor, rightNeighbor],
    );
    expect(withoutNeighbors, isNull);
    expect(withNeighbors, isNotNull);
  });

  test('periodic screentone background is reconstructed via pattern fill', () {
    final image = _solidImage(160, 120, 245, 245, 245);
    for (var y = 0; y < 120; y++) {
      for (var x = 0; x < 160; x++) {
        if ((x % 8 < 3) && (y % 8 < 3)) {
          final i = (y * 160 + x) * 4;
          image.pixels[i] = 120;
          image.pixels[i + 1] = 120;
          image.pixels[i + 2] = 120;
        }
      }
    }
    _fillRect(image, 50, 45, 70, 65, 10, 10, 10);
    _fillRect(image, 80, 45, 100, 65, 10, 10, 10);

    final mask = TextInpainter.computeMask(image, IntRect(40, 35, 115, 75));
    expect(mask, isNotNull);
    expect(mask!.backgroundColor, isNull);

    TextInpainter.eraseWithMask(image, mask);
    // Inside the erased glyph [50..70, 45..65]:
    // (56, 48) is on the dark dot phase (56%8==0 < 3, 48%8==0 < 3) -> ~120.
    // (60, 52) is on the light paper phase (60%8==4 >= 3, 52%8==4 >= 3) -> ~245.
    final darkPhase = (48 * image.width + 56) * 4;
    final lightPhase = (52 * image.width + 60) * 4;
    expect(image.pixels[darkPhase], inInclusiveRange(100, 145));
    expect(image.pixels[lightPhase], greaterThanOrEqualTo(225));
  });
}
