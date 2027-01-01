part of 'inpaint.dart';

// Reuse nearby matching screentone only when its repeated pattern can be
// measured on known pixels. Smooth paper and isolated artwork use the fill.
Uint8List _fillPattern(RgbaImage image, TextMask m) {
  final w = m.rw, h = m.rh, source = image.pixels;
  final samples = <int>[];
  final step = math.max(1, math.sqrt(w * h / 160).ceil());
  var minLum = 255, maxLum = 0;
  for (var y = 0; y < h; y += step) {
    for (var x = 0; x < w; x += step) {
      final at = y * w + x;
      if (m.mask[at] != 0) continue;
      samples.add(at);
      final value = source[((m.top + y) * image.width + m.left + x) * 4];
      minLum = math.min(minLum, value);
      maxLum = math.max(maxLum, value);
    }
  }
  if (samples.length < 24 || maxLum - minLum < 64) return m.mask;
  final middle = (maxLum + minLum) ~/ 2;
  var dark = 0;
  for (final at in samples) {
    final i = ((m.top + at ~/ w) * image.width + m.left + at % w) * 4;
    if (source[i] < middle) dark++;
  }
  if (dark < samples.length * .15 || dark > samples.length * .85) {
    return m.mask;
  }
  final candidates = <(double, int, int)>[];
  final distance = math.min(36, math.min(w, h) ~/ 2);
  for (var dy = -distance; dy <= distance; dy++) {
    for (var dx = -distance; dx <= distance; dx++) {
      if (dx * dx + dy * dy < 36) continue;
      var score = 0, count = 0;
      for (final at in samples) {
        final x = at % w, y = at ~/ w, sx = x + dx, sy = y + dy;
        if (sx < 0 ||
            sx >= w ||
            sy < 0 ||
            sy >= h ||
            m.mask[sy * w + sx] != 0) {
          continue;
        }
        final a = ((m.top + y) * image.width + m.left + x) * 4;
        final b = ((m.top + sy) * image.width + m.left + sx) * 4;
        for (var c = 0; c < 3; c++) {
          score += (source[a + c] - source[b + c]).abs();
        }
        count++;
      }
      if (count >= samples.length * .35 && score < count * 24) {
        candidates.add((score / count, dx, dy));
      }
    }
  }
  if (candidates.isEmpty) return m.mask;
  candidates.sort((a, b) {
    final cmp = a.$1.compareTo(b.$1);
    if (cmp != 0) return cmp;
    final dyCmp = a.$3.compareTo(b.$3);
    return dyCmp != 0 ? dyCmp : a.$2.compareTo(b.$2);
  });
  final remaining = Uint8List.fromList(m.mask);
  for (final (_, dx, dy) in candidates.take(12)) {
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (remaining[y * w + x] == 0) continue;
        final sx = x + dx, sy = y + dy;
        if (sx < 0 ||
            sx >= w ||
            sy < 0 ||
            sy >= h ||
            m.mask[sy * w + sx] != 0) {
          continue;
        }
        final a = ((m.top + y) * image.width + m.left + x) * 4;
        final b = ((m.top + sy) * image.width + m.left + sx) * 4;
        source.setRange(a, a + 4, source, b);
        remaining[y * w + x] = 0;
      }
    }
  }
  return remaining;
}

// Printed ink sometimes has a different pigment from the lines beneath it.
// Use a recurring ink colour only when the surrounding artwork has a clearly
// separate foreground colour. Monochrome line art keeps the geometry check.
(bool, Uint8List?) _isolateLetteringColor(
  RgbaImage image,
  Uint8List mask,
  int left,
  int top,
  int w,
  int h,
  IntRect area,
) {
  final counts = <int, int>{};
  final outside = <int>{};
  var count = 0;
  int rgb(int x, int y) {
    final i = ((top + y) * image.width + left + x) * 4;
    final p = image.pixels;
    return p[i] << 16 | p[i + 1] << 8 | p[i + 2];
  }

  int distance(int a, int b) => math.max(
    ((a >> 16) - (b >> 16)).abs(),
    math.max(
      (((a >> 8) & 255) - ((b >> 8) & 255)).abs(),
      ((a & 255) - (b & 255)).abs(),
    ),
  );
  final step = math.max(1, math.sqrt(w * h / 12000).ceil());
  for (var y = 0; y < h; y += step) {
    for (var x = 0; x < w; x += step) {
      if (mask[y * w + x] == 0) continue;
      final color = rgb(x, y);
      if (x < area.left ||
          x >= area.right ||
          y < area.top ||
          y >= area.bottom) {
        outside.add(color);
      } else {
        count++;
        final frequency = (counts[color] ?? 0) + 1;
        counts[color] = frequency;
      }
    }
  }
  if (outside.isEmpty) return (false, null);
  final inks = <(int, int)>[];
  for (final entry in counts.entries) {
    if (entry.value < 12 || entry.value < count * .12) continue;
    var gap = 255;
    for (final color in outside) {
      gap = math.min(gap, distance(entry.key, color));
    }
    if (gap >= 9) inks.add((entry.key, (gap * .55).round().clamp(4, 36)));
  }
  if (inks.isEmpty) return (false, null);
  Uint8List? excluded;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      if (mask[i] == 0) continue;
      final c = rgb(x, y);
      if (inks.any((ink) => distance(ink.$1, c) <= ink.$2)) continue;
      mask[i] = 0;
      var minInk = 255;
      for (final ink in inks) {
        minInk = math.min(minInk, distance(ink.$1, c));
      }
      var minOut = 255;
      for (final color in outside) {
        minOut = math.min(minOut, distance(color, c));
      }
      if (minOut <= minInk) {
        (excluded ??= Uint8List(w * h))[i] = 1;
      }
    }
  }
  return (true, excluded);
}

/// Checks 8-connected components so a diagonal or curved line stays whole.
/// Protects a long thin line and any strokes touching it, while allowing
/// disconnected glyphs in the same OCR rectangle to be erased.
(int, Uint8List?) _filterComponents(
  Uint8List mask,
  int width,
  int shortSide, {
  required bool uniformPaper,
}) {
  final n = mask.length;
  // A printed ellipsis can be a row of 2x2 dots on plain bubble paper.
  final minimumPixels = uniformPaper ? 2 : math.max(6, (n * .0008).round());
  final minimumSpan = math.max(16, (shortSide * 1.65).ceil());
  final thinWidth = (shortSide * .08).round().clamp(2, 4);
  final seen = Uint8List(n);
  final members = <int>[];
  final profile = Int32List(math.max(width, n ~/ width));
  Uint8List? protected;
  var kept = 0;
  for (var start = 0; start < n; start++) {
    if (mask[start] == 0 || seen[start] != 0) continue;
    members
      ..clear()
      ..add(start);
    seen[start] = 1;
    var minX = start % width, maxX = minX;
    var minY = start ~/ width, maxY = minY;
    for (var pos = 0; pos < members.length; pos++) {
      final i = members[pos];
      final x = i % width, y = i ~/ width;
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
      final firstX = math.max(0, x - 1), lastX = math.min(width - 1, x + 1);
      for (
        var row = math.max(0, i - x - width);
        row < n && row <= i - x + width;
        row += width
      ) {
        for (var next = row + firstX; next <= row + lastX; next++) {
          if (mask[next] == 0 || seen[next] != 0) continue;
          seen[next] = 1;
          members.add(next);
        }
      }
    }

    // Remove isolated dust but retain solid bold lettering and punctuation.
    if (members.length < minimumPixels) {
      for (final i in members) {
        mask[i] = 0;
      }
      continue;
    }
    final horizontal = maxX - minX >= maxY - minY;
    final span = horizontal ? maxX - minX + 1 : maxY - minY + 1;
    final crossesWindow =
        (minX == 0 && maxX == width - 1) ||
        (minY == 0 && maxY == n ~/ width - 1);
    if (span >= minimumSpan || crossesWindow) {
      profile.fillRange(0, span, 0);
      for (final i in members) {
        final at = horizontal ? i % width - minX : i ~/ width - minY;
        profile[at]++;
      }
      var thin = 0;
      for (var j = 0; j < span; j++) {
        if (profile[j] <= thinWidth) thin++;
      }
      if (crossesWindow || thin >= span * .55) {
        final keep = protected ??= Uint8List(n);
        // When a line continues through both edges, its thin sections tell
        // us where it passes through the lettering. Protect that trace and
        // erase the rest of the glyphs attached to it.
        final trace = crossesWindow
            ? _crossingLine(members, width, horizontal, span, shortSide)
            : null;
        for (final i in members) {
          if (trace != null) {
            final axis = horizontal ? i % width : i ~/ width;
            final across = horizontal ? i ~/ width : i % width;
            if ((across - trace[axis]).abs() > thinWidth / 2 + 1) {
              kept++;
              continue;
            }
          }
          mask[i] = 0;
          // Leave a one-pixel background rim for the nearest-colour fill.
          final x = i % width, y = i ~/ width;
          final left = math.max(0, x - 1), right = math.min(width, x + 2);
          final bottom = math.min(n ~/ width - 1, y + 1);
          for (var row = math.max(0, y - 1); row <= bottom; row++) {
            keep.fillRange(row * width + left, row * width + right, 1);
          }
        }
        continue;
      }
    }
    kept += members.length;
  }
  return (kept, protected);
}

/// Interpolates the centre of a line between unambiguous, thin sections.
List<double>? _crossingLine(
  List<int> pixels,
  int width,
  bool horizontal,
  int span,
  int shortSide,
) {
  final lo = List<int>.filled(span, 1 << 30);
  final hi = List<int>.filled(span, -1);
  for (final i in pixels) {
    final axis = horizontal ? i % width : i ~/ width;
    // A component touching two edges on its shorter axis can be a cluster
    // of letters or multiple intersecting lines. Preserve it conservatively.
    if (axis >= span) return null;
    final across = horizontal ? i ~/ width : i % width;
    lo[axis] = math.min(lo[axis], across);
    hi[axis] = math.max(hi[axis], across);
  }
  final maxWidth = (shortSide * .08).round().clamp(2, 4) + 2;
  final anchors = [
    for (var i = 0; i < span; i++)
      if (hi[i] >= lo[i] && hi[i] - lo[i] < maxWidth) i,
  ];
  if (anchors.length < span * .18 ||
      anchors.first > 2 ||
      anchors.last < span - 3) {
    return null;
  }
  double center(int i) => (lo[i] + hi[i]) / 2;
  final trace = List<double>.filled(span, center(anchors.first));
  var previous = anchors.first;
  for (final next in anchors.skip(1)) {
    final delta = center(next) - center(previous);
    if (next - previous > shortSide * 2 ||
        delta.abs() > (next - previous) * 1.5 + 2) {
      return null;
    }
    for (var i = previous + 1; i <= next; i++) {
      trace[i] = center(previous) + delta * (i - previous) / (next - previous);
    }
    previous = next;
  }
  trace.fillRange(previous, span, center(previous));
  return trace;
}
