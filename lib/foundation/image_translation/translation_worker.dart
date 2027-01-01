import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'ocr_image_ops.dart';

export 'ocr_image_ops.dart';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/image_translation/hf_tokenizer.dart';
import 'package:venera_unified/foundation/image_translation/ort_backend_check.dart';
import 'package:venera_unified/foundation/image_translation/ocr_preprocess_native.dart';
import 'package:venera_unified/foundation/image_translation/ort_ffi.dart';
import 'package:venera_unified/foundation/image_translation/text_detector_geometry.dart';
import 'package:venera_unified/foundation/image_translation/translation_types.dart';
import 'package:venera_unified/foundation/image_translation/translation_acceleration.dart';
import 'package:venera_unified/foundation/image_translation/translation_performance_config.dart';
import 'package:venera_unified/foundation/image_translation/worker_pool_selection.dart';
import 'package:venera_unified/foundation/file_system.dart';

part 'translation_worker_inference.dart';

/// Model file paths handed to the worker with each request; the worker has no
/// access to appdata/settings singletons.
class WorkerModelPaths {
  WorkerModelPaths({
    required this.detector,
    this.jaEncoder,
    this.jaDecoder,
    this.jaVocab,
    this.recModels = const {},
    this.recDicts = const {},
    this.recHeights = const {},
    this.recLanguages = const {},
    this.engines = const [],
  });

  final String detector;
  final String? jaEncoder;
  final String? jaDecoder;
  final String? jaVocab;

  /// engine -> rec model path ('zh5', 'zh', 'en', 'ko', or `custom_` + hash).
  final Map<String, String> recModels;
  final Map<String, String> recDicts;
  final Map<String, int> recHeights;

  /// engine -> language its text is labeled with when the script alone does
  /// not decide.
  final Map<String, String> recLanguages;

  /// Engines to try, in order. For 'auto' only line engines; 'ja' is placed
  /// by text direction.
  final List<String> engines;
}

/// Why a user-supplied model was rejected after download.
enum ModelCheckFailure {
  cannotRun,
  notRecognizer,
  notDetector,
  dictionaryMismatch,
}

class ModelCheckException implements Exception {
  const ModelCheckException(this.failure, {this.classes = 0, this.entries = 0});

  final ModelCheckFailure failure;
  final int classes;
  final int entries;

  @override
  String toString() => 'ModelCheckException($failure, $classes, $entries)';
}

/// Runs a PP-OCR recognition model once on a blank line and checks its output
/// against the dictionary. Off the main isolate: loading a model takes long.
Future<void> checkRecognitionModel(String model, String dict, int height) {
  return Isolate.run(() {
    var entries = File(dict).readAsLinesSync().length;
    OrtFfiSession session;
    OrtOutput output;
    try {
      session = OrtFfiSession.open(model, intraOpThreads: 1);
    } catch (_) {
      throw const ModelCheckException(ModelCheckFailure.cannotRun);
    }
    try {
      output = session
          .run({
            session.inputNames.first: OrtInput.float32(
              Float32List(3 * height * 160),
              [1, 3, height, 160],
            ),
          })
          .values
          .first;
    } catch (_) {
      throw const ModelCheckException(ModelCheckFailure.cannotRun);
    } finally {
      session.close();
    }
    if (output.shape.length != 3) {
      throw const ModelCheckException(ModelCheckFailure.notRecognizer);
    }
    // Classes are blank + dictionary, plus a space class on most models.
    var classes = output.shape.last;
    if (classes != entries + 1 && classes != entries + 2) {
      throw ModelCheckException(
        ModelCheckFailure.dictionaryMismatch,
        classes: classes,
        entries: entries,
      );
    }
  });
}

/// Runs a detection model once and checks it returns a DBNet probability map
/// the size of its input.
Future<void> checkDetectionModel(String model) {
  return Isolate.run(() {
    OrtFfiSession session;
    OrtOutput output;
    try {
      session = OrtFfiSession.open(model, intraOpThreads: 1);
    } catch (_) {
      throw const ModelCheckException(ModelCheckFailure.cannotRun);
    }
    try {
      output = session
          .run({
            session.inputNames.first: OrtInput.float32(
              Float32List(3 * 64 * 64),
              const [1, 3, 64, 64],
            ),
          })
          .values
          .first;
    } catch (_) {
      throw const ModelCheckException(ModelCheckFailure.cannotRun);
    } finally {
      session.close();
    }
    var s = output.shape;
    if (s.length != 4 || s[1] != 1 || s[2] != 64 || s[3] != 64) {
      throw const ModelCheckException(ModelCheckFailure.notDetector);
    }
  });
}

final _letter = RegExp(r'[\p{L}\p{M}]', unicode: true);

/// Whether [rune] is a letter of any script. Lets recognition and the
/// translatable-text filter accept Cyrillic, Thai, Arabic and the like, not
/// only CJK and ASCII.
bool isScriptLetter(int rune) => _letter.hasMatch(String.fromCharCode(rune));

/// Language of an OCR block from its script. Kana and Hangul decide on their
/// own; Han follows a Chinese or Japanese engine; Latin is English for the
/// built-in engines and the user's language for a custom one; any other
/// script takes the engine's language.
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

class _OcrPageRequest {
  _OcrPageRequest(
    this.id,
    this.pixels,
    this.width,
    this.height,
    this.sourceLang,
    this.paths,
    this.intraThreads,
    this.accelerationMode,
  );

  final int id;
  final TransferableTypedData pixels;
  final int width;
  final int height;

  /// 'auto' enables the vertical heuristic + fallback OCR chain.
  final String sourceLang;
  final WorkerModelPaths paths;
  final int intraThreads;
  final String accelerationMode;
}

class _OcrPageResult {
  const _OcrPageResult(this.blocks, this.usedProviders, this.fellBack);

  final List<OcrBlock> blocks;
  final List<String> usedProviders;
  final bool fellBack;
}

class _ReleaseRequest {
  const _ReleaseRequest();
}

class _WorkerResponse {
  _WorkerResponse(this.id, this.result, this.error);

  final int id;
  final Object? result;
  final String? error;
}

/// Resolves the OCR worker count without touching platform or settings state.
/// Kept public so the mobile memory policy can be covered by a pure unit test.
int resolveOcrPoolSize({
  required int requested,
  required int processorCount,
  required bool isMobile,
  required bool isDesktop,
  required String sourceLang,
  required bool hasJapaneseModel,
}) {
  if (isMobile &&
      (sourceLang == 'ja' || (sourceLang == 'auto' && hasJapaneseModel))) {
    return 1;
  }
  if (requested > 0) {
    return requested.clamp(1, isMobile ? 2 : 6);
  }
  var automatic = processorCount ~/ 2;
  return automatic.clamp(1, isDesktop ? 3 : 2);
}

/// Conservative page-local hint for auto OCR. Only the first two blocks with
/// unambiguous script evidence participate; a disagreement disables the hint.
/// Han-only text is deliberately not evidence, except vertical Japanese text.
class OcrPageEngineHint {
  String? _candidate;
  var _evidenceCount = 0;
  var _settled = false;

  String? get preferredEngine => _evidenceCount >= 2 ? _candidate : null;

  void observe({
    required String text,
    required String language,
    required String engine,
    required bool isVertical,
  }) {
    if (_settled) return;
    var signal = strongOcrEngineSignal(
      text: text,
      language: language,
      engine: engine,
      isVertical: isVertical,
    );
    if (signal == null) return;
    if (_candidate == null) {
      _candidate = signal;
      _evidenceCount = 1;
      return;
    }
    _settled = true;
    if (_candidate == signal) {
      _evidenceCount = 2;
    } else {
      _candidate = null;
      _evidenceCount = 0;
    }
  }
}

String? strongOcrEngineSignal({
  required String text,
  required String language,
  required String engine,
  required bool isVertical,
}) {
  if (language != engine) return null;
  var hasKana = false;
  var hasHangul = false;
  var hasHan = false;
  var hasLatin = false;
  for (var rune in text.runes) {
    if ((rune >= 0x3040 && rune <= 0x30FF) ||
        (rune >= 0x31F0 && rune <= 0x31FF)) {
      hasKana = true;
    } else if ((rune >= 0xAC00 && rune <= 0xD7AF) ||
        (rune >= 0x1100 && rune <= 0x11FF)) {
      hasHangul = true;
    } else if ((rune >= 0x4E00 && rune <= 0x9FFF) ||
        (rune >= 0x3400 && rune <= 0x4DBF)) {
      hasHan = true;
    } else if ((rune >= 0x41 && rune <= 0x5A) ||
        (rune >= 0x61 && rune <= 0x7A)) {
      hasLatin = true;
    }
  }
  if (language == 'ja' && (hasKana || (engine == 'ja' && isVertical))) {
    return engine;
  }
  if (language == 'ko' && hasHangul) return engine;
  if (language == 'en' && hasLatin && !hasHan) return engine;
  return null;
}

// ===========================================================================
// Main-isolate client
// ===========================================================================

/// Handle to the translation worker isolate. All heavy work — preprocessing,
/// ONNX inference (via the FFI binding), decoding loops — runs inside the
/// worker, so nothing here can jank the UI.
/// Pool of OCR worker isolates. All heavy work — preprocessing, ONNX inference,
/// decoding — runs inside a worker, so nothing here janks the UI. Concurrent
/// [ocrPage] calls fan out across workers instead of queuing on one, so the
/// reader's two in-flight pages and the pre-translation pipeline's overlapped
/// groups get real parallelism on multi-core devices.
class TranslationWorker {
  TranslationWorker._();

  static final instance = TranslationWorker._();

  final _workers = <_IsolateWorker>[];

  bool _isWarm = false;

  /// Whether a recognition request has already come back. Until it has, the
  /// next one also pays for loading the ONNX models into a fresh isolate —
  /// seconds on mobile — which the task list shows as its own stage rather
  /// than as a recognition step that appears to hang.
  bool get isWarm => _isWarm;

  int _poolSize(String sourceLang, WorkerModelPaths paths) {
    var n = TranslationPerformanceConfig.effective.ocrWorkers;
    return resolveOcrPoolSize(
      requested: n,
      processorCount: Platform.numberOfProcessors,
      isMobile: App.isMobile,
      isDesktop: App.isDesktop,
      sourceLang: sourceLang,
      hasJapaneseModel: paths.jaEncoder != null,
    );
  }

  Future<List<OcrBlock>> ocrPage(
    RgbaImage image, {
    required String sourceLang,
    required WorkerModelPaths paths,
  }) {
    var poolSize = _poolSize(sourceLang, paths);
    _trimIdleWorkers(poolSize);
    // Keep total ONNX intra-op threads ~= cores: dividing by the pool size
    // avoids oversubscribing the CPU (which would make more workers slower).
    var intraThreads = (Platform.numberOfProcessors ~/ poolSize).clamp(1, 4);
    var worker = _pickWorker(poolSize);
    var accelerationMode = TranslationAcceleration.selected.name;
    return worker
        .ocrPage(
          image,
          sourceLang: sourceLang,
          paths: paths,
          intraThreads: intraThreads,
          accelerationMode: accelerationMode,
        )
        .then((result) {
          TranslationAcceleration.recordRun(
            usedProviders: result.usedProviders,
            fellBack: result.fellBack,
          );
          return result.blocks;
        })
        .whenComplete(() => _isWarm = true);
  }

  _IsolateWorker _pickWorker(int poolSize) {
    var eligibleCount = math.min(poolSize, _workers.length);
    // Prefer an idle existing worker — avoids spawning (and re-loading models
    // into) a new isolate when load is low.
    for (var w in _workers.take(eligibleCount)) {
      if (w.pendingCount == 0) return w;
    }
    // Under capacity and all busy: add a worker for more parallelism.
    if (eligibleCount < poolSize) {
      var worker = _IsolateWorker();
      _workers.insert(eligibleCount, worker);
      return worker;
    }
    // At capacity: dispatch to the least-busy worker.
    var idx = pickLeastBusyIndex([
      for (var w in _workers.take(poolSize)) w.pendingCount,
    ]);
    return _workers[idx];
  }

  void _trimIdleWorkers(int poolSize) {
    for (var i = _workers.length - 1; i >= poolSize; i--) {
      if (_workers[i].pendingCount != 0) continue;
      _workers.removeAt(i).dispose();
    }
  }

  /// Frees model memory in every worker (sessions re-create lazily).
  void release() {
    for (var w in _workers) {
      w.release();
    }
    // Sessions re-create lazily, so the next request pays the load again.
    _isWarm = false;
  }

  /// Kills all worker isolates; they restart lazily on the next request.
  void dispose() {
    for (var w in _workers) {
      w.dispose();
    }
    _workers.clear();
  }
}

/// A single OCR worker isolate. Owns its ONNX sessions (lazily loaded on first
/// request, so an unused worker costs no model memory).
class _IsolateWorker {
  Isolate? _isolate;
  SendPort? _sendPort;
  Future<void>? _starting;
  ReceivePort? _receivePort;
  final _pending = <int, Completer<Object?>>{};
  int _nextId = 0;

  int get pendingCount => _pending.length;

  Future<void> _ensureStarted() async {
    if (_sendPort != null) return;
    if (_starting != null) return _starting;
    var completer = Completer<void>();
    _starting = completer.future;
    var port = ReceivePort();
    _receivePort = port;
    port.listen((message) {
      if (message is SendPort) {
        _sendPort = message;
        completer.complete();
      } else if (message is _WorkerResponse) {
        var pending = _pending.remove(message.id);
        if (pending == null) return;
        if (message.error != null) {
          pending.completeError(Exception(message.error));
        } else {
          pending.complete(message.result);
        }
      }
    });
    try {
      _isolate = await Isolate.spawn(
        _workerMain,
        port.sendPort,
        debugName: 'imageTranslationWorker',
      );
    } catch (e) {
      _starting = null;
      completer.completeError(e);
      rethrow;
    }
    await completer.future;
    _starting = null;
  }

  Future<T> _request<T>(Object Function(int id) build) async {
    await _ensureStarted();
    var id = _nextId++;
    var completer = Completer<Object?>();
    _pending[id] = completer;
    _sendPort!.send(build(id));
    return await completer.future as T;
  }

  Future<_OcrPageResult> ocrPage(
    RgbaImage image, {
    required String sourceLang,
    required WorkerModelPaths paths,
    required int intraThreads,
    required String accelerationMode,
  }) {
    return _request<_OcrPageResult>(
      (id) => _OcrPageRequest(
        id,
        TransferableTypedData.fromList([image.pixels]),
        image.width,
        image.height,
        sourceLang,
        paths,
        intraThreads,
        accelerationMode,
      ),
    );
  }

  void release() {
    _sendPort?.send(const _ReleaseRequest());
  }

  void dispose() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _sendPort = null;
    _starting = null;
    _receivePort?.close();
    _receivePort = null;
    for (var pending in _pending.values) {
      pending.completeError(Exception('Translation worker disposed'));
    }
    _pending.clear();
  }
}

// ===========================================================================
// Worker isolate
// ===========================================================================

void _workerMain(SendPort mainPort) {
  var port = ReceivePort();
  mainPort.send(port.sendPort);
  var state = _WorkerState();
  port.listen((message) {
    if (message is _OcrPageRequest) {
      try {
        var result = state.ocrPage(message);
        mainPort.send(_WorkerResponse(message.id, result, null));
      } catch (e, s) {
        mainPort.send(_WorkerResponse(message.id, null, '$e\n$s'));
      }
    } else if (message is _ReleaseRequest) {
      state.release();
    }
  });
}
