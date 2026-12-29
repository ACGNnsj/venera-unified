part of 'ort_ffi.dart';

/// Minimal, synchronous binding to the ONNX Runtime C API.
///
/// The runtime library itself is bundled by the flutter_onnxruntime plugin
/// (onnxruntime.dll next to the exe on Windows, libonnxruntime.so in the APK,
/// ...). We bypass the plugin's platform channels entirely: its handlers run
/// inference on the platform thread and copy multi-MB tensors through the
/// message codec, which froze the UI. This binding is only ever used inside
/// the translation worker isolate, where blocking is fine.
///
/// The OrtApi struct is a stable, append-only table of function pointers; the
/// indices below were extracted from onnxruntime_c_api.h and are valid for
/// every 1.x release.
class OrtRuntime {
  OrtRuntime._(this._api, this.defaultExecutionProviders, this.runtimeSource);

  static OrtRuntime? _instance;

  final Pointer<Pointer<Void>> _api;

  /// 会话默认按这个顺序尝试挂 EP（见 [executionProvidersForPlatform]）：
  /// Windows ML 运行时是 ['DML']，Android 是 ['XNNPACK']，iOS/macOS 是
  /// ['CoreML']，其它平台（含随包分发的纯 CPU 运行库）为空，表示直接用默认
  /// CPU EP。
  final List<String> defaultExecutionProviders;

  /// 实际载入的运行库说明，启动日志用。
  final String runtimeSource;

  static const _ortApiVersion = 16;

  /// 同一 EP 的挂载失败只打一次日志，避免 OCR 每页重复刷屏。
  static final _loggedProviderFailures = <String>{};

  // ONNXTensorElementDataType
  static const typeFloat32 = 1;
  static const typeInt64 = 7;

  static OrtRuntime open() {
    if (_instance != null) {
      return _instance!;
    }
    var choice = resolveOrtRuntime();
    var opened = _openLibrary(choice);
    var lib = opened.library;
    // const OrtApiBase* OrtGetApiBase(); OrtApiBase = { GetApi, GetVersionString }
    var getApiBase = lib
        .lookupFunction<
          Pointer<Pointer<Void>> Function(),
          Pointer<Pointer<Void>> Function()
        >('OrtGetApiBase');
    var apiBase = getApiBase();
    var getApi = apiBase[0]
        .cast<NativeFunction<Pointer<Pointer<Void>> Function(Uint32)>>()
        .asFunction<Pointer<Pointer<Void>> Function(int)>();
    var api = getApi(_ortApiVersion);
    if (api == nullptr) {
      throw Exception('ONNX Runtime API version $_ortApiVersion unavailable');
    }
    return _instance = OrtRuntime._(
      api,
      opened.executionProviders,
      opened.source,
    );
  }

  static ({
    DynamicLibrary library,
    List<String> executionProviders,
    String source,
  })
  _openLibrary(OrtRuntimeChoice choice) {
    if (choice.isWindowsMl) {
      try {
        return (
          library: DynamicLibrary.open(choice.windowsMlDllPath!),
          executionProviders: choice.executionProviders,
          source: 'windows-ml ${choice.windowsMlDllPath}',
        );
      } catch (_) {
        // 框架包里的 DLL 载入失败（权限、版本、依赖缺失）就当没有它，
        // 继续往下试随包分发的那份。
      }
    }
    var candidates = <String Function()>[];
    if (Platform.isWindows) {
      candidates.add(() => 'onnxruntime.dll');
    } else if (Platform.isAndroid || Platform.operatingSystem == 'ohos') {
      candidates.add(() => 'libonnxruntime.so');
    } else if (Platform.isLinux) {
      // Try the soname first: it matches the copy the plugin already loaded,
      // avoiding a second copy of the runtime in this process (VeneraX@51bbdd4d).
      candidates.add(() => 'libonnxruntime.so.1');
      candidates.add(() => 'libonnxruntime.so');
    } else {
      candidates.add(() => 'libonnxruntime.dylib');
    }
    // 选了 Windows ML 却没能载入它的运行时：此时手里这份是纯 CPU 的，
    // 别再拿 DML 去试。其余情况沿用平台候选（Android 的 XNNPACK、
    // iOS/macOS 的 CoreML）。
    var fallbackProviders = choice.isWindowsMl
        ? const <String>[]
        : choice.executionProviders;
    Object? lastError;
    // On iOS/macOS the runtime may be statically linked into the process.
    try {
      var process = DynamicLibrary.process();
      if (process.providesSymbol('OrtGetApiBase')) {
        return (
          library: process,
          executionProviders: fallbackProviders,
          source: 'process',
        );
      }
    } catch (_) {}
    for (var candidate in candidates) {
      try {
        return (
          library: DynamicLibrary.open(candidate()),
          executionProviders: fallbackProviders,
          source: candidate(),
        );
      } catch (e) {
        lastError = e;
      }
    }
    throw Exception('Failed to load ONNX Runtime library: $lastError');
  }

  // --- OrtApi table indices (see class comment) ---
  static const _iGetErrorMessage = 2;
  static const _iCreateEnv = 3;
  static const _iCreateSession = 7;
  static const _iRun = 9;
  static const _iCreateSessionOptions = 10;
  static const _iSetIntraOpNumThreads = 24;
  // 通用的 SessionOptionsAppendExecutionProvider（1.12 起）：DML 没有专用的 C 入口，
  // 要按 provider_name='DML' 走这条；CUDA 另有专用槽位。
  static const _iAppendExecutionProvider = 216;
  static const _iSessionGetInputCount = 30;
  static const _iSessionGetOutputCount = 31;
  static const _iSessionGetInputName = 36;
  static const _iSessionGetOutputName = 37;
  static const _iCreateTensorWithDataAsOrtValue = 49;
  static const _iGetTensorMutableData = 51;
  static const _iGetDimensionsCount = 61;
  static const _iGetDimensions = 62;
  static const _iGetTensorShapeElementCount = 64;
  static const _iGetTensorTypeAndShape = 65;
  static const _iCreateCpuMemoryInfo = 69;
  static const _iAllocatorFree = 76;
  static const _iGetAllocatorWithDefaultOptions = 78;
  static const _iReleaseStatus = 93;
  static const _iReleaseSession = 95;
  static const _iReleaseValue = 96;
  static const _iReleaseTensorTypeAndShapeInfo = 99;
  static const _iReleaseSessionOptions = 100;

  // Cached typed function lookups.
  late final _getErrorMessage = _api[_iGetErrorMessage]
      .cast<NativeFunction<Pointer<Utf8> Function(Pointer<Void>)>>()
      .asFunction<Pointer<Utf8> Function(Pointer<Void>)>();
  late final _releaseStatus = _releaser(_iReleaseStatus);

  void Function(Pointer<Void>) _releaser(int index) {
    return _api[index]
        .cast<NativeFunction<Void Function(Pointer<Void>)>>()
        .asFunction<void Function(Pointer<Void>)>();
  }

  /// Throws if [status] is an error; releases it either way.
  void _check(Pointer<Void> status) {
    if (status == nullptr) return;
    var message = _getErrorMessage(status).toDartString();
    _releaseStatus(status);
    throw Exception('ONNX Runtime error: $message');
  }

  /// 挂一个执行提供者；失败抛异常（异常里带 ORT 的错误文本）。
  ///
  /// 统一走通用入口 [SessionOptionsAppendExecutionProvider]，按名字交给运行库
  /// 自己的注册表查。NNAPI 曾经只能靠专用导出符号，但它从 Android 15 起被
  /// 弃用、Android 17 的部分设备已经不再带 `libneuralnetworks.so`，候选里
  /// 已移除（实测见 doc/experiments/image_translation.zh.md）。
  void _applyExecutionProvider(Pointer<Void> options, String provider) {
    // Core ML uses ORT's default logger during registration.
    env;
    _appendGenericExecutionProvider(options, provider);
  }

  void _appendGenericExecutionProvider(Pointer<Void> options, String provider) {
    // OrtStatus* SessionOptionsAppendExecutionProvider(
    //     OrtSessionOptions*, const char* provider_name,
    //     const char* const* keys, const char* const* values, size_t num_keys)
    var append = _api[_iAppendExecutionProvider]
        .cast<
          NativeFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Utf8>,
              Pointer<Pointer<Utf8>>,
              Pointer<Pointer<Utf8>>,
              Size,
            )
          >
        >()
        .asFunction<
          Pointer<Void> Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Pointer<Utf8>>,
            Pointer<Pointer<Utf8>>,
            int,
          )
        >();
    var name = provider.toNativeUtf8();
    try {
      _check(append(options, name, nullptr, nullptr, 0));
    } finally {
      calloc.free(name);
    }
  }

  /// 逐项探测候选 EP 能否在当前运行库/设备上挂载。
  ///
  /// 只建 session options 并 append，不建会话，不跑推理，开销很小。
  List<OrtExecutionProviderProbe> probeExecutionProviders() {
    return [for (var provider in defaultExecutionProviders) _probe(provider)];
  }

  OrtExecutionProviderProbe _probe(String provider) {
    var optionsOut = calloc<Pointer<Void>>();
    Pointer<Void>? options;
    try {
      var createOptions = _api[_iCreateSessionOptions]
          .cast<
            NativeFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>
          >()
          .asFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>();
      _check(createOptions(optionsOut));
      options = optionsOut.value;
      _applyExecutionProvider(options, provider);
      return OrtExecutionProviderProbe(name: provider, available: true);
    } on Exception catch (e) {
      return OrtExecutionProviderProbe(
        name: provider,
        available: false,
        detail: _shortError(e),
      );
    } finally {
      if (options != null) _releaser(_iReleaseSessionOptions)(options);
      calloc.free(optionsOut);
    }
  }

  /// 启动时打印一次诊断：平台/ABI、用哪份运行库、候选 EP 与可挂载性。
  ///
  /// 日志前缀统一为 `[ORT]`，真机排障时 `adb logcat | grep '\[ORT\]'` 即可。
  static Future<void> logStartupDiagnostics() async {
    try {
      var choice = resolveOrtRuntime();
      debugPrint(
        '[ORT] platform=${Platform.operatingSystem} '
        '${Platform.operatingSystemVersion} abi=${Abi.current()}',
      );
      debugPrint(
        '[ORT] runtime=${choice.isWindowsMl ? 'Windows ML ${choice.windowsMlDllPath}' : 'bundled'} '
        'candidates=${choice.executionProviders.isEmpty ? '[CPU]' : choice.executionProviders}',
      );
      var rt = open();
      debugPrint('[ORT] loaded=${rt.runtimeSource} api=$_ortApiVersion');
      var probes = rt.probeExecutionProviders();
      if (probes.isEmpty) {
        debugPrint('[ORT] CPU: 可用（无加速候选）');
        return;
      }
      for (var probe in probes) {
        debugPrint('[ORT] ${probe.describe()}');
      }
      debugPrint('[ORT] CPU: 可用（默认回退）');
    } catch (e) {
      debugPrint('[ORT] 启动诊断失败：${_shortError(e)}');
    }
  }

  Pointer<Void>? _env;
  Pointer<Void>? _memoryInfo;
  Pointer<Void>? _allocator;

  Pointer<Void> get env {
    if (_env == null) {
      var createEnv = _api[_iCreateEnv]
          .cast<
            NativeFunction<
              Pointer<Void> Function(
                Int32,
                Pointer<Utf8>,
                Pointer<Pointer<Void>>,
              )
            >
          >()
          .asFunction<
            Pointer<Void> Function(int, Pointer<Utf8>, Pointer<Pointer<Void>>)
          >();
      var out = calloc<Pointer<Void>>();
      var name = 'venera'.toNativeUtf8();
      try {
        _check(createEnv(3 /* ORT_LOGGING_LEVEL_ERROR */, name, out));
        _env = out.value;
      } finally {
        calloc.free(out);
        calloc.free(name);
      }
    }
    return _env!;
  }

  Pointer<Void> get memoryInfo {
    if (_memoryInfo == null) {
      var create = _api[_iCreateCpuMemoryInfo]
          .cast<
            NativeFunction<
              Pointer<Void> Function(Int32, Int32, Pointer<Pointer<Void>>)
            >
          >()
          .asFunction<
            Pointer<Void> Function(int, int, Pointer<Pointer<Void>>)
          >();
      var out = calloc<Pointer<Void>>();
      try {
        _check(create(0 /* OrtDeviceAllocator */, 0 /* default */, out));
        _memoryInfo = out.value;
      } finally {
        calloc.free(out);
      }
    }
    return _memoryInfo!;
  }

  Pointer<Void> get allocator {
    if (_allocator == null) {
      var get = _api[_iGetAllocatorWithDefaultOptions]
          .cast<
            NativeFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>
          >()
          .asFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>();
      var out = calloc<Pointer<Void>>();
      try {
        _check(get(out));
        _allocator = out.value;
      } finally {
        calloc.free(out);
      }
    }
    return _allocator!;
  }

  void allocatorFree(Pointer<Void> p) {
    var free = _api[_iAllocatorFree]
        .cast<
          NativeFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Void>)>
        >()
        .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Void>)>();
    _check(free(allocator, p));
  }
}
