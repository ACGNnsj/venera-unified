part of 'translation_worker.dart';

class _WorkerState {
  final _sessions = <String, OrtFfiSession>{};
  final _cpuSessions = <String, OrtFfiSession>{};
  final _charsets = <String, List<String>>{};
  WordPieceVocab? _jaVocab;
  int _intraThreads = 2;

  /// worker 生命周期内已确认加速 EP 输出与 CPU 参考一致的模型路径。
  ///
  /// 验证一次即可：加速 EP 的误差来自算子实现与设备能力，与具体哪一页
  /// 无关；每页重复双跑会白白多算一遍 CPU 推理。
  final _verifiedModels = <String>{};

  /// 本页加速 EP 输出偏差过大、已整体回退 CPU。
  bool _cpuOnly = false;

  String _accelerationMode = TranslationBackend.auto.name;
  String? _explicitProvider;
  final _pageUsedProviders = <String>{};
  bool _pageFellBack = false;

  /// worker 生命周期内被判定不可信的模型路径；之后一直走 CPU。
  final _rejectedModels = <String>{};

  OrtFfiSession _session(String path) {
    if (_cpuOnly) {
      return _cpuSession(path);
    }
    if (_rejectedModels.contains(path)) {
      _pageFellBack = true;
      return _cpuSession(path);
    }
    final existing = _sessions[path];
    if (existing != null) {
      if (existing.executionProvider == null &&
          (_explicitProvider != null ||
              OrtRuntime.open().defaultExecutionProviders.isNotEmpty)) {
        _pageFellBack = true;
      }
      return existing;
    }
    final explicit = _explicitProvider;
    if (explicit != null) {
      try {
        final opened = OrtFfiSession.open(
          path,
          intraOpThreads: _intraThreads,
          executionProvider: explicit,
        );
        _sessions[path] = opened;
        return opened;
      } on Exception catch (e) {
        debugPrint('[ORT] 指定的 $explicit 不可用，回退 CPU：$e');
        _rejectedModels.add(path);
        _pageFellBack = true;
        return _cpuSession(path);
      }
    }
    final opened = OrtFfiSession.open(path, intraOpThreads: _intraThreads);
    if (opened.executionProvider == null &&
        OrtRuntime.open().defaultExecutionProviders.isNotEmpty) {
      _pageFellBack = true;
    }
    _sessions[path] = opened;
    return opened;
  }

  OrtFfiSession _cpuSession(String path) {
    return _cpuSessions.putIfAbsent(
      path,
      () => OrtFfiSession.openCpu(path, intraOpThreads: _intraThreads),
    );
  }

  /// 用同一组输入跑 [path]，首次遇到非 CPU 会话时先与 CPU 参考比对。
  ///
  /// 通过则继续用加速输出并记下该模型；不通过则本页剩余推理全部回退 CPU
  /// （[_cpuOnly]），且该模型在 worker 生命周期内不再尝试加速。
  Map<String, OrtOutput> _run(
    String path,
    Map<String, OrtInput> Function(OrtFfiSession session) build,
  ) {
    if (_cpuOnly) {
      var cpu = _cpuSession(path);
      _pageUsedProviders.add('CPU');
      return cpu.run(build(cpu));
    }
    var session = _session(path);
    var inputs = build(session);
    if (session.executionProvider == null || _verifiedModels.contains(path)) {
      _pageUsedProviders.add(session.executionProvider ?? 'CPU');
      return session.run(inputs);
    }
    var checked = runAgainstCpuReference(
      accelerated: session,
      cpu: _cpuSession(path),
      inputs: inputs,
    );
    debugPrint('[ORT] ${checked.check.describe()}');
    if (!checked.check.accepted) {
      _cpuOnly = true;
      _pageFellBack = true;
      _rejectedModels.add(path);
      _pageUsedProviders.add('CPU');
      return checked.outputs;
    }
    _verifiedModels.add(path);
    _pageUsedProviders.add(session.executionProvider!);
    return checked.outputs;
  }

  /// decoder 用 argmax 读取，不需要整份 logits；首次用加速 EP 时仍做一次
  /// 双跑比对，决定这一页 decoder 走哪份会话。
  OrtFfiSession _decoderSession(
    String path,
    Map<String, OrtInput> Function(OrtFfiSession session) build,
  ) {
    if (_cpuOnly) {
      _pageUsedProviders.add('CPU');
      return _cpuSession(path);
    }
    var session = _session(path);
    if (session.executionProvider == null || _verifiedModels.contains(path)) {
      _pageUsedProviders.add(session.executionProvider ?? 'CPU');
      return session;
    }
    var checked = runAgainstCpuReference(
      accelerated: session,
      cpu: _cpuSession(path),
      inputs: build(session),
    );
    debugPrint('[ORT] ${checked.check.describe()}');
    if (!checked.check.accepted) {
      _cpuOnly = true;
      _pageFellBack = true;
      _rejectedModels.add(path);
      _pageUsedProviders.add('CPU');
      return _cpuSession(path);
    }
    _verifiedModels.add(path);
    _pageUsedProviders.add(session.executionProvider!);
    return session;
  }

  void release() {
    for (var session in _sessions.values) {
      session.close();
    }
    _sessions.clear();
    for (var session in _cpuSessions.values) {
      session.close();
    }
    _cpuSessions.clear();
    _verifiedModels.clear();
    _rejectedModels.clear();
    _jaVocab = null;
  }

  // -------------------------------------------------------------------------
  // OCR page
  // -------------------------------------------------------------------------

  _OcrPageResult ocrPage(_OcrPageRequest req) {
    if (req.accelerationMode != _accelerationMode) {
      release();
      _accelerationMode = req.accelerationMode;
    }
    final backend = TranslationBackend.fromSetting(_accelerationMode);
    _explicitProvider = backend.ortProviderName;
    _intraThreads = req.intraThreads;
    _cpuOnly = backend == TranslationBackend.cpu;
    _pageUsedProviders.clear();
    _pageFellBack = false;
    var image = RgbaImage(
      req.width,
      req.height,
      req.pixels.materialize().asUint8List(),
    );
    var boxes = _detectBoxes(image, req.paths);
    if (boxes.isEmpty) {
      return _OcrPageResult(
        const [],
        _pageUsedProviders.toList(),
        _pageFellBack,
      );
    }
    var clusters = clusterOcrBoxes(boxes, image.width, image.height);
    clusters.sort((a, b) => ocrBoundsOf(a).top.compareTo(ocrBoundsOf(b).top));
    const maxBlocks = 32;
    if (clusters.length > maxBlocks) {
      clusters = clusters.sublist(0, maxBlocks);
    }

    var blocks = <OcrBlock>[];
    var pageHint = OcrPageEngineHint();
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
      var recognized = _recognizeBlock(
        image,
        cluster,
        bounds,
        req,
        preferredEngine: pageHint.preferredEngine,
      );
      var text = recognized.text;
      var lang = recognized.language;
      text = text.trim();
      if (text.isEmpty) continue;
      if (req.sourceLang == 'auto') {
        pageHint.observe(
          text: text,
          language: lang,
          engine: recognized.engine,
          isVertical: bounds.height > bounds.width * 1.3,
        );
      }
      // Median line height across the cluster's line boxes ≈ the original
      // glyph height, so the renderer can size the translation to match the
      // source text instead of stretching it to fill the (often much taller)
      // detected block box — a short line in a tall box otherwise ballooned.
      var lineHeight = _medianLineHeight(cluster);
      blocks.add(
        OcrBlock(
          rect: bounds,
          eraseRect: eraseBounds,
          eraseRects: eraseLines,
          text: text,
          language: lang,
          backgroundColor: colors.$1,
          textColor: colors.$2,
          lineHeight: lineHeight,
        ),
      );
    }
    return _OcrPageResult(blocks, _pageUsedProviders.toList(), _pageFellBack);
  }

  /// Median height of a cluster's line boxes — an estimate of the original
  /// glyph height, used to size the translation to the source text.
  int _medianLineHeight(List<IntRect> lines) {
    if (lines.isEmpty) return 0;
    var heights = [for (var l in lines) l.height]..sort();
    return heights[heights.length ~/ 2];
  }

  /// OCR one block. In 'auto' mode a vertical block prefers the Japanese
  /// engine and horizontal blocks try the installed engines in order until
  /// one produces plausible text; the language is then derived from the
  /// recognized script.
  ({String text, String language, String engine}) _recognizeBlock(
    RgbaImage image,
    List<IntRect> lines,
    IntRect bounds,
    _OcrPageRequest req, {
    String? preferredEngine,
  }) {
    var paths = req.paths;
    var hasJa = paths.jaEncoder != null;

    List<String> engineOrder;
    if (req.sourceLang != 'auto') {
      engineOrder = paths.engines;
    } else {
      var vertical = bounds.height > bounds.width * 1.3;
      engineOrder = <String>{
        ?preferredEngine,
        if (vertical && hasJa) 'ja',
        ...paths.engines,
        if (!vertical && hasJa) 'ja',
      }.toList();
    }

    for (var engine in engineOrder) {
      String text;
      if (engine == 'ja') {
        if (!hasJa) continue;
        text = _mangaOcr(image, bounds, paths);
      } else {
        if (!paths.recModels.containsKey(engine)) continue;
        text = _recognizeLines(image, lines, engine, paths);
      }
      text = text.trim();
      if (_isPlausible(text)) {
        var engineLang = engine == 'ja'
            ? 'ja'
            : paths.recLanguages[engine] ?? engine;
        return (
          text: text,
          language: detectBlockLanguage(text, engineLang),
          engine: engine,
        );
      }
    }
    // No engine produced plausible text: return empty so the block is dropped
    // rather than emitting garbled OCR — that region then shows the original
    // art untouched (no erase, no lettering) instead of a mistranslation.
    return (text: '', language: 'unknown', engine: 'unknown');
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

  // ----- detection -----

  List<IntRect> _detectBoxes(RgbaImage image, WorkerModelPaths paths) {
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
        paths.detector,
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
        if (!boxes.any((b) => ocrIou(b, box) > 0.5)) {
          boxes.add(box);
        }
      }
      if (bottom >= image.height) break;
      top = bottom - tileOverlap;
    }
    return boxes;
  }

  // ----- Japanese OCR (manga-ocr) -----

  String _mangaOcr(RgbaImage image, IntRect bounds, WorkerModelPaths paths) {
    _jaVocab ??= WordPieceVocab.fromFileSync(paths.jaVocab!);
    var pixels = ocrCropNormalized(image, bounds, 224, 224);
    var hidden = _run(
      paths.jaEncoder!,
      (session) => {
        session.inputNames.first: OrtInput.float32(pixels, const [
          1,
          3,
          224,
          224,
        ]),
      },
    ).values.first;

    const startToken = 2;
    const eosToken = 3;
    const maxTokens = 80;
    var ids = <int>[startToken];
    var decoder = _decoderSession(
      paths.jaDecoder!,
      (session) => {
        'input_ids': OrtInput.int64(Int64List.fromList(ids), [1, ids.length]),
        'encoder_hidden_states': OrtInput.float32(hidden.data, hidden.shape),
      },
    );
    while (ids.length < maxTokens) {
      var next = decoder.runArgmaxLastRow({
        'input_ids': OrtInput.int64(Int64List.fromList(ids), [1, ids.length]),
        'encoder_hidden_states': OrtInput.float32(hidden.data, hidden.shape),
      }, decoder.outputNames.first);
      if (next == eosToken) break;
      ids.add(next);
      // Greedy decoding can fall into repetition loops on hard crops
      // (stylized fonts, screentone backgrounds), which came out as garbage
      // strings. Cut the sequence when the tail starts repeating.
      if (_hasRepetitionLoop(ids)) {
        ids.removeRange(ids.length - 3, ids.length);
        break;
      }
    }
    return _jaVocab!.decode(ids.sublist(1));
  }

  /// True when the tail of [ids] repeats: the same trigram twice in a row,
  /// or four identical tokens.
  bool _hasRepetitionLoop(List<int> ids) {
    var n = ids.length;
    if (n >= 4 &&
        ids[n - 1] == ids[n - 2] &&
        ids[n - 2] == ids[n - 3] &&
        ids[n - 3] == ids[n - 4]) {
      return true;
    }
    if (n >= 6) {
      var repeated = true;
      for (var i = 0; i < 3; i++) {
        if (ids[n - 1 - i] != ids[n - 4 - i]) {
          repeated = false;
          break;
        }
      }
      if (repeated) return true;
    }
    return false;
  }

  // ----- Line OCR (PP-OCR CTC) -----

  String _recognizeLines(
    RgbaImage image,
    List<IntRect> lines,
    String lang,
    WorkerModelPaths paths,
  ) {
    var modelPath = paths.recModels[lang]!;
    var charset = _charsets.putIfAbsent(lang, () {
      var dict = File(paths.recDicts[lang]!).readAsLinesSync();
      return ['', ...dict.map((line) => line.isEmpty ? ' ' : line), ' '];
    });
    var height = paths.recHeights[lang] ?? 48;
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
        modelPath,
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
      // Native library not built for this platform; Dart fallback below.
    }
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
}
