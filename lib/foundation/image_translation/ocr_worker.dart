import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import 'ocr_preprocess_native.dart';
import 'ocr_types.dart';
import 'ort_backend_check.dart';
import 'ort_ffi.dart';
import 'ocr_image_ops.dart';
import 'text_detector_geometry.dart';

export 'ocr_image_ops.dart';

/// Request handed to the OCR worker. All fields cross isolate boundaries.
class OcrPageRequest {
  OcrPageRequest({
    required this.pixels,
    required this.width,
    required this.height,
    required this.detector,
    required this.recModel,
    required this.recDict,
    this.recHeight = 48,
    this.intraOpThreads,
    this.forceCpu = false,
    this.verifiedModels = const {},
  });

  final TransferableTypedData pixels;
  final int width;
  final int height;
  final String detector;
  final String recModel;
  final String recDict;
  final int recHeight;
  final int? intraOpThreads;

  /// 之前页面已经确认 NNAPI 输出可信的模型路径；本页跳过重复比对。
  final Set<String> verifiedModels;

  /// 之前某页比对失败过；本页直接走 CPU。
  final bool forceCpu;
}

/// 一页 OCR 的结果，附带 NNAPI 比对结论。
class OcrPageOutcome {
  const OcrPageOutcome({
    required this.blocks,
    required this.verifiedModels,
    required this.accelerationRejected,
  });

  final List<OcrBlock> blocks;

  /// 本页验证通过的模型路径（调用方应与已有集合合并）。
  final Set<String> verifiedModels;

  /// 本页是否因 NNAPI 输出偏差过大而回退 CPU。
  final bool accelerationRejected;
}

/// Recognizes one page: detect -> cluster -> recognize. Runs inside
/// `Isolate.run`; blocking ORT calls are fine here.
///
/// Ported from VeneraX `translation_worker.dart`, cut down to the single
/// Japanese PP-OCRv4 line engine this release ships: no engine chain, no manga
/// OCR, no page-level engine hint, no translation or rendering stages.
OcrPageOutcome runOcrPage(OcrPageRequest req) {
  var worker = _OcrPageWorker(req);
  try {
    var pixels = req.pixels.materialize().asUint8List();
    var blocks = worker.recognize(
      RgbaImage(req.width, req.height, pixels),
      req,
    );
    return OcrPageOutcome(
      blocks: blocks,
      verifiedModels: worker.verifiedModels,
      accelerationRejected: worker.accelerationRejected,
    );
  } finally {
    worker.close();
  }
}

final _letter = RegExp(r'[\p{L}\p{M}]', unicode: true);

/// Whether [rune] is a letter of any script. Lets recognition and the
/// translatable-text filter accept Cyrillic, Thai, Arabic and the like, not
/// only CJK and ASCII.
bool isScriptLetter(int rune) => _letter.hasMatch(String.fromCharCode(rune));

/// Language of an OCR block from its script. Kana decides on its own; Han
/// follows a Chinese or Japanese engine; Latin is English for the built-in
/// engines; any other script takes the engine's language.
String detectBlockLanguage(String text, String engineLang) {
  var kana = 0, hangul = 0, han = 0, latin = 0;
  for (var r in text.runes) {
    if ((r >= 0x3040 && r <= 0x30FF) || (r >= 0x31F0 && r <= 0x31FF)) {
      kana++;
    } else if ((r >= 0xAC00 && r <= 0xD7AF) || (r >= 0x1100 && r <= 0x11FF)) {
      hangul++;
    } else if ((r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF)) {
      han++;
    } else if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) {
      latin++;
    }
  }
  const builtIn = {'ja', 'zh', 'en', 'ko'};
  if (kana > 0) return 'ja';
  if (hangul > 0) return 'ko';
  if (han > 0) {
    if (engineLang == 'ja' || engineLang.startsWith('zh')) return engineLang;
    return 'zh';
  }
  if (latin > 0) return builtIn.contains(engineLang) ? 'en' : engineLang;
  return engineLang;
}

class _OcrPageWorker {
  _OcrPageWorker(OcrPageRequest req)
    : intraOpThreads = req.intraOpThreads,
      _cpuOnly = req.forceCpu,
      verifiedModels = {...req.verifiedModels};

  final int? intraOpThreads;
  final _sessions = <String, OrtFfiSession>{};
  final _cpuSessions = <String, OrtFfiSession>{};
  final _charsets = <String, List<String>>{};

  /// 之前页面里已确认加速 EP 输出与 CPU 一致的模型路径。
  final Set<String> verifiedModels;

  /// 本页是否整体回退 CPU。
  bool _cpuOnly;

  /// 本页是否有模型的加速 EP 输出偏差过大。
  bool accelerationRejected = false;

  OrtFfiSession _session(String path) {
    if (_cpuOnly) return _cpuSession(path);
    return _sessions.putIfAbsent(
      path,
      () => OrtFfiSession.open(path, intraOpThreads: intraOpThreads),
    );
  }

  OrtFfiSession _cpuSession(String path) {
    return _cpuSessions.putIfAbsent(
      path,
      () => OrtFfiSession.openCpu(path, intraOpThreads: intraOpThreads),
    );
  }

  /// 首次用某个模型的加速 EP 会话时，先与 CPU 参考做一次双跑比对。
  Map<String, OrtOutput> _run(
    String path,
    Map<String, OrtInput> Function(OrtFfiSession session) build,
  ) {
    if (_cpuOnly) {
      var cpu = _cpuSession(path);
      return cpu.run(build(cpu));
    }
    var session = _session(path);
    var inputs = build(session);
    if (session.executionProvider == null || verifiedModels.contains(path)) {
      return session.run(inputs);
    }
    var checked = runAgainstCpuReference(
      accelerated: session,
      cpu: _cpuSession(path),
      inputs: inputs,
    );
    debugPrint('[OCR] ${checked.check.describe()}');
    if (!checked.check.accepted) {
      _cpuOnly = true;
      accelerationRejected = true;
      return checked.outputs;
    }
    verifiedModels.add(path);
    return checked.outputs;
  }

  void close() {
    for (var session in _sessions.values) {
      session.close();
    }
    _sessions.clear();
    for (var session in _cpuSessions.values) {
      session.close();
    }
    _cpuSessions.clear();
  }

  List<OcrBlock> recognize(RgbaImage image, OcrPageRequest req) {
    var boxes = _detectBoxes(image, req);
    var clusters = clusterOcrBoxes(boxes, image.width, image.height);
    var blocks = <OcrBlock>[];
    for (var cluster in clusters) {
      var detectedBounds = ocrBoundsOf(cluster);
      var eraseBounds = detectedBounds.inflated(
        2,
        2,
        image.width,
        image.height,
      );
      // DBNet already expands each component in post-processing. Keep the
      // individual line boxes tight; the inpainter adds its own tiny glyph
      // guard and must not reach into artwork between lines.
      var eraseLines = [
        for (var line in cluster)
          line.inflated(0, 0, image.width, image.height),
      ];
      var bounds = detectedBounds.inflated(4, 4, image.width, image.height);
      if (bounds.width < 8 || bounds.height < 8) continue;
      var colors = ocrSampleColors(image, bounds);
      var text = _recognizeLines(image, cluster, req).trim();
      if (!_isPlausible(text)) continue;
      var lineHeight = _medianLineHeight(cluster);
      blocks.add(
        OcrBlock(
          rect: bounds,
          eraseRect: eraseBounds,
          eraseRects: eraseLines,
          text: text,
          language: detectBlockLanguage(text, 'ja'),
          backgroundColor: colors.$1,
          textColor: colors.$2,
          lineHeight: lineHeight,
        ),
      );
    }
    return blocks;
  }

  bool _isPlausible(String text) {
    if (text.length < 2) return false;
    var meaningful = text.runes
        .where(
          (r) => r > 0x2E80 || (r >= 0x30 && r <= 0x7A) || isScriptLetter(r),
        )
        .length;
    return meaningful >= math.max(2, text.length ~/ 2);
  }

  /// Median height of a cluster's line boxes — an estimate of the original
  /// glyph height, used to size the translation to the source text.
  int _medianLineHeight(List<IntRect> lines) {
    if (lines.isEmpty) return 0;
    var heights = [for (var l in lines) l.height]..sort();
    return heights[heights.length ~/ 2];
  }

  // ----- detection -----

  List<IntRect> _detectBoxes(RgbaImage image, OcrPageRequest req) {
    var boxes = <IntRect>[];
    const tileHeight = 1280;
    const tileOverlap = 128;
    var top = 0;
    while (top < image.height) {
      var bottom = math.min(image.height, top + tileHeight);
      var tile = RgbaImage(
        image.width,
        bottom - top,
        Uint8List.sublistView(
          image.pixels,
          top * image.width * 4,
          bottom * image.width * 4,
        ),
      );
      OcrDetInput input;
      try {
        final d = OcrPreprocessNative.detPreprocess(tile);
        input = OcrDetInput(d.tensor, d.width, d.height);
      } catch (_) {
        // Native library not built for this platform; Dart fallback.
        input = ocrDetPreprocess(tile);
      }
      var output = _run(
        req.detector,
        (session) => {
          session.inputNames.first: OrtInput.float32(input.tensor, [
            1,
            3,
            input.height,
            input.width,
          ]),
        },
      ).values.first;
      List<IntRect> tileBoxes;
      try {
        tileBoxes = OcrPreprocessNative.detPostprocess(
          output.data,
          input.width,
          input.height,
          tile.width,
          tile.height,
        );
      } catch (_) {
        // Native library missing or overflowed; Dart fallback with oriented
        // DBNet box geometry.
        tileBoxes = postprocessTextDetections(
          output.data,
          input.width,
          input.height,
          tile.width,
          tile.height,
        );
      }
      for (var box in tileBoxes) {
        box.top += top;
        box.bottom += top;
        if (keepBoxForTest(boxes, box)) {
          boxes.add(box);
        }
      }
      if (bottom >= image.height) break;
      top = bottom - tileOverlap;
    }
    return boxes;
  }

  // ----- Line OCR (PP-OCR CTC) -----

  String _recognizeLines(
    RgbaImage image,
    List<IntRect> lines,
    OcrPageRequest req,
  ) {
    var charset = _charsets.putIfAbsent('ja', () {
      var dict = File(req.recDict).readAsLinesSync();
      return ['', ...dict.map((line) => line.isEmpty ? ' ' : line), ' '];
    });
    var height = req.recHeight;
    // Vertical columns read right to left; horizontal lines top to bottom.
    var vertical = lines.any(ocrIsVerticalLine);
    var sorted = [...lines]
      ..sort(
        (a, b) =>
            vertical ? b.right.compareTo(a.right) : a.top.compareTo(b.top),
      );
    var parts = <String>[];
    for (var line in sorted) {
      var rect = line.inflated(2, 2, image.width, image.height);
      if (rect.width < 8 || rect.height < 8) continue;
      // The line models read left to right only: a column squeezed to one
      // line height came out empty. Turned 90° counter-clockwise, its top
      // glyph lands on the left, the way PP-OCR itself feeds vertical text.
      var rotate = ocrIsVerticalLine(rect);
      var runLength = rotate ? rect.height : rect.width;
      var thickness = rotate ? rect.width : rect.height;
      var outW = (runLength * height / math.max(1, thickness)).round().clamp(
        16,
        960,
      );
      outW = (outW / 8).ceil() * 8;
      // Both paths try native first; missing library falls back to Dart.
      Uint8List resized;
      if (!rotate) {
        try {
          resized = OcrPreprocessNative.resizeRegion(image, rect, outW, height);
        } catch (_) {
          // Native library not built for this platform; Dart fallback.
          resized = resizeTextLine(image, rect, outW, height);
        }
      } else {
        try {
          resized = OcrPreprocessNative.resizeTextLineRotated(
            image,
            rect,
            outW,
            height,
          );
        } catch (_) {
          resized = resizeTextLine(image, rect, outW, height, rotate: true);
        }
      }
      var tensor = ocrNormalize(resized, outW, height);
      var output = _run(
        req.recModel,
        (session) => {
          session.inputNames.first: OrtInput.float32(tensor, [
            1,
            3,
            height,
            outW,
          ]),
        },
      ).values.first;
      var text = _ctcDecode(output.data, output.shape.last, charset);
      if (text.trim().isNotEmpty) {
        parts.add(text.trim());
      }
    }
    return parts.join(' ');
  }

  String _ctcDecode(Float32List probs, int classes, List<String> charset) {
    try {
      return OcrPreprocessNative.ctcDecode(probs, classes, charset);
    } catch (_) {
      // Native library not built for this platform; Dart fallback.
      return ctcDecodeForTest(probs, classes, charset);
    }
  }
}

// ===========================================================================
// Pure image math (worker side)
// ===========================================================================

// ---- Rust C-ABI migration bridges (native/ocr_preprocess) ----
// Each bridge below is the single source of truth for its hot loop:
// the worker delegates to it, and the native test pins it against Rust.
// Zero behavior change; ORT inference untouched.
@visibleForTesting
Uint8List resizeRegionForTest(
  RgbaImage src,
  IntRect region,
  int outW,
  int outH,
) => ocrResizeRegion(src, region, outW, outH);

@visibleForTesting
({Float32List tensor, int width, int height}) detPreprocessForTest(
  RgbaImage tile,
) {
  final d = ocrDetPreprocess(tile);
  return (tensor: d.tensor, width: d.width, height: d.height);
}

@visibleForTesting
Float32List normalizeForTest(Uint8List resized, int outW, int outH) =>
    ocrNormalize(resized, outW, outH);

@visibleForTesting
String ctcDecodeForTest(Float32List probs, int classes, List<String> charset) {
  var steps = probs.length ~/ classes;
  var buffer = StringBuffer();
  var prev = 0;
  for (var t = 0; t < steps; t++) {
    var best = 0;
    var bestScore = probs[t * classes];
    for (var c = 1; c < classes; c++) {
      var score = probs[t * classes + c];
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    if (best != 0 && best != prev && best < charset.length) {
      buffer.write(charset[best]);
    }
    prev = best;
  }
  return buffer.toString().trim();
}

@visibleForTesting
bool keepBoxForTest(List<IntRect> kept, IntRect box) =>
    !kept.any((b) => ocrIou(b, box) > 0.5);

@visibleForTesting
List<IntRect> dedupBoxesForTest(List<IntRect> boxes) {
  final kept = <IntRect>[];
  for (final box in boxes) {
    if (keepBoxForTest(kept, box)) kept.add(box);
  }
  return kept;
}
