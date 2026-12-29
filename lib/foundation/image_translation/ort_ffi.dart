import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show debugPrint;

import 'ort_runtime_choice.dart';

part 'ort_ffi_runtime.dart';

/// 一个 EP 在当前运行库/设备上能否挂载。
class OrtExecutionProviderProbe {
  const OrtExecutionProviderProbe({
    required this.name,
    required this.available,
    this.detail,
  });

  final String name;

  final bool available;

  final String? detail;

  String describe() {
    if (available) return '$name: 可用';
    return '$name: 不可用${detail == null ? '' : '（$detail）'}';
  }
}

String _shortError(Object error) {
  var text = error.toString().replaceFirst('Exception: ', '');
  if (text.length <= 200) return text;
  return '${text.substring(0, 200)}…';
}

/// A float32 or int64 input tensor description.
class OrtInput {
  OrtInput.float32(Float32List this.f32Data, this.shape) : i64Data = null;

  OrtInput.int64(Int64List this.i64Data, this.shape) : f32Data = null;

  final Float32List? f32Data;

  final Int64List? i64Data;

  final List<int> shape;
}

/// One inference output: float data plus its shape. [data] is a copy owned by
/// Dart, safe to use after the run.
class OrtOutput {
  OrtOutput(this.data, this.shape);

  final Float32List data;

  final List<int> shape;
}

/// Synchronous inference session. Only use inside a worker isolate.
class OrtFfiSession {
  OrtFfiSession._(
    this._rt,
    this._session,
    this.inputNames,
    this.outputNames,
    this.executionProvider,
  );

  final OrtRuntime _rt;

  final Pointer<Void> _session;

  final List<String> inputNames;

  final List<String> outputNames;

  /// 实际生效的执行提供者；null 表示默认的 CPU EP。
  ///
  /// 'DML' 需要带 DirectML 的运行库，'XNNPACK' 需要 Android 版，'CoreML'
  /// 需要带 CoreML EP 的 Apple 版（onnxruntime-objc pod 即带）；
  /// 运行库里没编进对应 EP 时就挂不上，[open] 会继续试下一个。
  final String? executionProvider;

  /// 建会话。[executionProvider] 明确指定时只要它，失败直接抛错（便于诊断）；
  /// 传 null 时按运行库的候选顺序逐个尝试，最后落到 CPU：GPU/NPU 会话建不起来
  /// （驱动、显存、算子不支持）时功能本身照旧可用，而不是把整页翻译报错。
  static OrtFfiSession open(
    String modelPath, {
    int? intraOpThreads,
    String? executionProvider,
  }) {
    var rt = OrtRuntime.open();
    if (executionProvider != null) {
      return _open(rt, modelPath, intraOpThreads, executionProvider);
    }
    for (var candidate in rt.defaultExecutionProviders) {
      try {
        return _open(rt, modelPath, intraOpThreads, candidate);
      } on Exception catch (e) {
        // 这台设备上建不起来，换下一个候选。同一 EP 只记一次，避免 OCR
        // 每页重复刷日志。
        if (OrtRuntime._loggedProviderFailures.add(candidate)) {
          debugPrint('[ORT] $candidate 建会话失败，尝试下一个：${_shortError(e)}');
        }
      }
    }
    debugPrint('[ORT] 加速 EP 均不可用，本页使用 CPU');
    return _open(rt, modelPath, intraOpThreads, null);
  }

  /// 建一个纯 CPU 会话，不尝试任何 EP。
  ///
  /// 用于加速 EP 输出比对：同一模型同时持有加速与 CPU 两份会话，首轮双跑后
  /// 只保留通过比对的那份输出。
  static OrtFfiSession openCpu(String modelPath, {int? intraOpThreads}) {
    return _open(OrtRuntime.open(), modelPath, intraOpThreads, null);
  }

  static OrtFfiSession _open(
    OrtRuntime rt,
    String modelPath,
    int? intraOpThreads,
    String? executionProvider,
  ) {
    // Core ML uses ORT's default logger during registration, before CreateSession.
    final env = rt.env;
    var optionsOut = calloc<Pointer<Void>>();
    var sessionOut = calloc<Pointer<Void>>();
    Pointer<Void>? options;
    try {
      var createOptions = rt._api[OrtRuntime._iCreateSessionOptions]
          .cast<
            NativeFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>
          >()
          .asFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>();
      rt._check(createOptions(optionsOut));
      options = optionsOut.value;
      if (intraOpThreads != null) {
        var setThreads = rt._api[OrtRuntime._iSetIntraOpNumThreads]
            .cast<
              NativeFunction<Pointer<Void> Function(Pointer<Void>, Int32)>
            >()
            .asFunction<Pointer<Void> Function(Pointer<Void>, int)>();
        rt._check(setThreads(options, intraOpThreads));
      }
      if (executionProvider != null) {
        rt._applyExecutionProvider(options, executionProvider);
      }

      // ORTCHAR_T is wchar_t (UTF-16) on Windows and char (UTF-8) elsewhere.
      Pointer<Void> pathPtr;
      if (Platform.isWindows) {
        var units = modelPath.codeUnits;
        var p = calloc<Uint16>(units.length + 1);
        p.asTypedList(units.length + 1)
          ..setRange(0, units.length, units)
          ..[units.length] = 0;
        pathPtr = p.cast();
      } else {
        pathPtr = modelPath.toNativeUtf8().cast();
      }
      try {
        var createSession = rt._api[OrtRuntime._iCreateSession]
            .cast<
              NativeFunction<
                Pointer<Void> Function(
                  Pointer<Void>,
                  Pointer<Void>,
                  Pointer<Void>,
                  Pointer<Pointer<Void>>,
                )
              >
            >()
            .asFunction<
              Pointer<Void> Function(
                Pointer<Void>,
                Pointer<Void>,
                Pointer<Void>,
                Pointer<Pointer<Void>>,
              )
            >();
        rt._check(createSession(env, pathPtr, options, sessionOut));
      } finally {
        calloc.free(pathPtr);
      }
      var session = sessionOut.value;
      var inputNames = _names(
        rt,
        session,
        OrtRuntime._iSessionGetInputCount,
        OrtRuntime._iSessionGetInputName,
      );
      var outputNames = _names(
        rt,
        session,
        OrtRuntime._iSessionGetOutputCount,
        OrtRuntime._iSessionGetOutputName,
      );
      return OrtFfiSession._(
        rt,
        session,
        inputNames,
        outputNames,
        executionProvider,
      );
    } finally {
      if (options != null) {
        rt._releaser(OrtRuntime._iReleaseSessionOptions)(options);
      }
      calloc.free(optionsOut);
      calloc.free(sessionOut);
    }
  }

  static List<String> _names(
    OrtRuntime rt,
    Pointer<Void> session,
    int countIndex,
    int nameIndex,
  ) {
    var getCount = rt._api[countIndex]
        .cast<
          NativeFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>
        >()
        .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>();
    var getName = rt._api[nameIndex]
        .cast<
          NativeFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Size,
              Pointer<Void>,
              Pointer<Pointer<Utf8>>,
            )
          >
        >()
        .asFunction<
          Pointer<Void> Function(
            Pointer<Void>,
            int,
            Pointer<Void>,
            Pointer<Pointer<Utf8>>,
          )
        >();
    var countOut = calloc<Size>();
    var nameOut = calloc<Pointer<Utf8>>();
    try {
      rt._check(getCount(session, countOut));
      var names = <String>[];
      for (var i = 0; i < countOut.value; i++) {
        rt._check(getName(session, i, rt.allocator, nameOut));
        names.add(nameOut.value.toDartString());
        rt.allocatorFree(nameOut.value.cast());
      }
      return names;
    } finally {
      calloc.free(countOut);
      calloc.free(nameOut);
    }
  }

  /// Runs the session. Returns outputs in [requestedOutputs] order (all
  /// outputs when null). Blocking; worker isolate only.
  Map<String, OrtOutput> run(
    Map<String, OrtInput> inputs, {
    List<String>? requestedOutputs,
  }) {
    var outputs = requestedOutputs ?? outputNames;
    return _execute(inputs, outputs, (values) {
      var result = <String, OrtOutput>{};
      for (var i = 0; i < outputs.length; i++) {
        result[outputs[i]] = _readOutput(values[i]);
      }
      return result;
    });
  }

  /// Runs the session and returns the argmax over the LAST row of a
  /// [rows, vocab]-shaped output, reading native memory directly. This is the
  /// hot path of greedy decoding: the full logits tensor (dozens of MB per
  /// step) is never copied into Dart.
  int runArgmaxLastRow(Map<String, OrtInput> inputs, String outputName) {
    return _execute(inputs, [outputName], (values) {
      var value = values[0];
      var (shape, elementCount) = _readShape(value);
      var vocab = shape.last;
      var dataOut = calloc<Pointer<Void>>();
      try {
        var getData = _rt._api[OrtRuntime._iGetTensorMutableData]
            .cast<
              NativeFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
              >
            >()
            .asFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
            >();
        _rt._check(getData(value, dataOut));
        var lastRow = (dataOut.value.cast<Float>() + (elementCount - vocab))
            .asTypedList(vocab);
        var best = 0;
        var bestScore = lastRow[0];
        for (var i = 1; i < vocab; i++) {
          if (lastRow[i] > bestScore) {
            bestScore = lastRow[i];
            best = i;
          }
        }
        return best;
      } finally {
        calloc.free(dataOut);
      }
    });
  }

  T _execute<T>(
    Map<String, OrtInput> inputs,
    List<String> outputs,
    T Function(List<Pointer<Void>> outputValues) read,
  ) {
    var rt = _rt;
    var inputCount = inputs.length;
    var nativeBuffers = <Pointer<Void>>[];
    var inputValues = calloc<Pointer<Void>>(inputCount);
    var inputNamePtrs = calloc<Pointer<Utf8>>(inputCount);
    var outputNamePtrs = calloc<Pointer<Utf8>>(outputs.length);
    var outputValues = calloc<Pointer<Void>>(outputs.length);
    var utf8Names = <Pointer<Utf8>>[];
    try {
      var createTensor = rt._api[OrtRuntime._iCreateTensorWithDataAsOrtValue]
          .cast<
            NativeFunction<
              Pointer<Void> Function(
                Pointer<Void>, // memory info
                Pointer<Void>, // data
                Size, // data length in bytes
                Pointer<Int64>, // shape
                Size, // shape length
                Int32, // element type
                Pointer<Pointer<Void>>,
              )
            >
          >()
          .asFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              int,
              Pointer<Int64>,
              int,
              int,
              Pointer<Pointer<Void>>,
            )
          >();
      var index = 0;
      var valueOut = calloc<Pointer<Void>>();
      try {
        for (var entry in inputs.entries) {
          var input = entry.value;
          Pointer<Void> dataPtr;
          int byteLength;
          int elementType;
          if (input.f32Data != null) {
            var data = input.f32Data!;
            var p = calloc<Float>(data.length);
            p.asTypedList(data.length).setAll(0, data);
            dataPtr = p.cast();
            byteLength = data.length * 4;
            elementType = OrtRuntime.typeFloat32;
          } else {
            var data = input.i64Data!;
            var p = calloc<Int64>(data.length);
            p.asTypedList(data.length).setAll(0, data);
            dataPtr = p.cast();
            byteLength = data.length * 8;
            elementType = OrtRuntime.typeInt64;
          }
          nativeBuffers.add(dataPtr);
          var shapePtr = calloc<Int64>(input.shape.length);
          shapePtr.asTypedList(input.shape.length).setAll(0, input.shape);
          nativeBuffers.add(shapePtr.cast());
          rt._check(
            createTensor(
              rt.memoryInfo,
              dataPtr,
              byteLength,
              shapePtr,
              input.shape.length,
              elementType,
              valueOut,
            ),
          );
          inputValues[index] = valueOut.value;
          var namePtr = entry.key.toNativeUtf8();
          utf8Names.add(namePtr);
          inputNamePtrs[index] = namePtr;
          index++;
        }
      } finally {
        calloc.free(valueOut);
      }
      for (var i = 0; i < outputs.length; i++) {
        var namePtr = outputs[i].toNativeUtf8();
        utf8Names.add(namePtr);
        outputNamePtrs[i] = namePtr;
        outputValues[i] = nullptr;
      }

      var runFn = rt._api[OrtRuntime._iRun]
          .cast<
            NativeFunction<
              Pointer<Void> Function(
                Pointer<Void>, // session
                Pointer<Void>, // run options
                Pointer<Pointer<Utf8>>, // input names
                Pointer<Pointer<Void>>, // input values
                Size,
                Pointer<Pointer<Utf8>>, // output names
                Size,
                Pointer<Pointer<Void>>, // output values
              )
            >
          >()
          .asFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Pointer<Utf8>>,
              Pointer<Pointer<Void>>,
              int,
              Pointer<Pointer<Utf8>>,
              int,
              Pointer<Pointer<Void>>,
            )
          >();
      rt._check(
        runFn(
          _session,
          nullptr,
          inputNamePtrs,
          inputValues,
          inputCount,
          outputNamePtrs,
          outputs.length,
          outputValues,
        ),
      );

      return read([for (var i = 0; i < outputs.length; i++) outputValues[i]]);
    } finally {
      var releaseValue = rt._releaser(OrtRuntime._iReleaseValue);
      for (var i = 0; i < inputCount; i++) {
        if (inputValues[i] != nullptr) releaseValue(inputValues[i]);
      }
      for (var i = 0; i < outputs.length; i++) {
        if (outputValues[i] != nullptr) releaseValue(outputValues[i]);
      }
      for (var p in nativeBuffers) {
        calloc.free(p);
      }
      for (var p in utf8Names) {
        calloc.free(p);
      }
      calloc.free(inputValues);
      calloc.free(inputNamePtrs);
      calloc.free(outputNamePtrs);
      calloc.free(outputValues);
    }
  }

  /// Reads a tensor's shape and total element count.
  (List<int>, int) _readShape(Pointer<Void> value) {
    var rt = _rt;
    var infoOut = calloc<Pointer<Void>>();
    Pointer<Void>? info;
    try {
      var getInfo = rt._api[OrtRuntime._iGetTensorTypeAndShape]
          .cast<
            NativeFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
            >
          >()
          .asFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
          >();
      rt._check(getInfo(value, infoOut));
      info = infoOut.value;

      var dimCountOut = calloc<Size>();
      var elementCountOut = calloc<Size>();
      try {
        var getDimCount = rt._api[OrtRuntime._iGetDimensionsCount]
            .cast<
              NativeFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Size>)
              >
            >()
            .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>();
        rt._check(getDimCount(info, dimCountOut));
        var dims = calloc<Int64>(dimCountOut.value);
        try {
          var getDims = rt._api[OrtRuntime._iGetDimensions]
              .cast<
                NativeFunction<
                  Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, Size)
                >
              >()
              .asFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, int)
              >();
          rt._check(getDims(info, dims, dimCountOut.value));
          var shape = List<int>.generate(dimCountOut.value, (i) => dims[i]);

          var getElementCount = rt._api[OrtRuntime._iGetTensorShapeElementCount]
              .cast<
                NativeFunction<
                  Pointer<Void> Function(Pointer<Void>, Pointer<Size>)
                >
              >()
              .asFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Size>)
              >();
          rt._check(getElementCount(info, elementCountOut));
          return (shape, elementCountOut.value);
        } finally {
          calloc.free(dims);
        }
      } finally {
        calloc.free(dimCountOut);
        calloc.free(elementCountOut);
      }
    } finally {
      if (info != null) {
        rt._releaser(OrtRuntime._iReleaseTensorTypeAndShapeInfo)(info);
      }
      calloc.free(infoOut);
    }
  }

  OrtOutput _readOutput(Pointer<Void> value) {
    var rt = _rt;
    var (shape, elementCount) = _readShape(value);
    var dataOut = calloc<Pointer<Void>>();
    try {
      var getData = rt._api[OrtRuntime._iGetTensorMutableData]
          .cast<
            NativeFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
            >
          >()
          .asFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
          >();
      rt._check(getData(value, dataOut));
      // Copy out: the OrtValue is released right after this call.
      var view = dataOut.value.cast<Float>().asTypedList(elementCount);
      return OrtOutput(Float32List.fromList(view), shape);
    } finally {
      calloc.free(dataOut);
    }
  }

  void close() {
    _rt._releaser(OrtRuntime._iReleaseSession)(_session);
  }
}
