import 'package:venera_unified/foundation/operation_failure.dart';
import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/io.dart';
import 'package:enough_convert/enough_convert.dart';
import 'package:flutter/foundation.dart'
    show FlutterError, FlutterErrorDetails, protected, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/asn1/asn1_parser.dart';
import 'package:pointycastle/asn1/primitives/asn1_integer.dart';
import 'package:pointycastle/asn1/primitives/asn1_sequence.dart';
import 'package:pointycastle/asymmetric/api.dart';
import 'package:pointycastle/asymmetric/pkcs1.dart';
import 'package:pointycastle/asymmetric/rsa.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:pointycastle/block/modes/cfb.dart';
import 'package:pointycastle/block/modes/ecb.dart';
import 'package:pointycastle/block/modes/ofb.dart';
import 'package:uuid/uuid.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_locale.dart';
import 'package:venera_unified/foundation/js_pool.dart';
import 'package:venera_unified/network/app_dio.dart';
import 'package:venera_unified/network/cache.dart';
import 'package:venera_unified/network/cookie_jar.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/network/proxy.dart';
import 'package:venera_unified/network/request_scope.dart';
import 'package:venera_unified/foundation/init.dart';

import 'consts.dart';
import 'js_crypto_native.dart';
import 'js_html_documents.dart';
import 'log.dart';

import 'js_types.dart';

export 'js_types.dart';

part 'js_engine_api.dart';
part 'js_engine_bridge.dart';
part 'js_engine_internal.dart';
part 'js_object_lifecycle.dart';

/// Identity belongs to one native runtime, never just the reusable source key.
class JsSourceIdentity {
  const JsSourceIdentity(this.engine, this.id);
  final JsEngine engine;
  final String id;

  @override
  bool operator ==(Object other) =>
      other is JsSourceIdentity &&
      identical(engine, other.engine) &&
      id == other.id;
  @override
  int get hashCode => Object.hash(identityHashCode(engine), id);
}

class JsSourceDataBridge {
  final Object? Function(JsSourceIdentity identity, String key, String dataKey)
  loadData;

  final void Function(
    JsSourceIdentity identity,
    String key,
    String dataKey,
    Object? data,
  )
  saveData;

  final void Function(JsSourceIdentity identity, String key, String dataKey)
  deleteData;

  final Object? Function(
    JsSourceIdentity identity,
    String key,
    String settingKey,
  )
  loadSetting;

  final bool Function(JsSourceIdentity identity, String key) isLogged;

  const JsSourceDataBridge({
    required this.loadData,
    required this.saveData,
    required this.deleteData,
    required this.loadSetting,
    required this.isLogged,
  });
}

abstract interface class JsUiMessageHandler {
  Object? handleUIMessage(
    Map<String, dynamic> message, {
    required JsEngine engine,
  });
}

class JsEngine with _JSEngineApi, Init {
  factory JsEngine() => _cache ?? (_cache = JsEngine._create());

  static JsEngine? _cache;

  JsEngine._create() : this.create();

  /// Owns clients returned by the factory and releases them with this engine.
  /// [loadInitScript] supplies the initialization image for this runtime and
  /// its compute workers. Each worker evaluates the image in a fresh runtime;
  /// unconditional top-level compute would recursively initialize more workers.
  JsEngine.create({
    Dio Function()? createHttpClient,
    Future<Uint8List> Function()? loadInitScript,
    JsPoolEngine Function(Uint8List)? createComputeWorker,
    JsUiMessageHandler? uiMessageHandler,
  }) : _uiMessageHandler = uiMessageHandler,
       _createHttpClient = createHttpClient ?? _newHttpClient,
       _loadInitScript = loadInitScript ?? _readInitScript,
       _createComputeWorker = createComputeWorker ?? _newComputeWorker;

  final Dio Function() _createHttpClient;
  final Future<Uint8List> Function() _loadInitScript;
  final JsPoolEngine Function(Uint8List) _createComputeWorker;
  Uint8List? _computeScript;
  JSPool? _computePool;
  final _computeClosures = <JSPool, Future<void>>{};
  bool _disposed = false;
  final _temporaryClients = <Dio>{};
  final _retiredClients = <Dio>{};
  final _httpScopes = <RequestScope>{};
  final _delays = <Timer, Completer<void>>{};
  final _pendingHttp = <Future<void>>{};
  final _bridgeDrains = <FlutterQjs, Set<Future<void>>>{};
  final _bridgeResults = <FlutterQjs, Set<Completer<dynamic>>>{};
  final _nativeReleases = <Future<void>>{};
  final _adapterDrains = <RHttpAdapter, Future<void>>{};
  final _failedAdapterDrains = <RHttpAdapter>{};
  final _shutdownFailures =
      <({String resource, Object error, StackTrace stack})>[];
  Future<void>? _closeFuture;
  final _pendingResults = <Completer<dynamic>>{};
  final _ownedReferences = Set<_OwnedJsReference>.identity();
  final _htmlDocuments = JsHtmlDocuments(logWarning: Log.warning);
  final _ownedByRawReference = Expando<_OwnedJsReference>();
  final _callbackInvocations = <_JsCallbackInvocation>{};

  @visibleForTesting
  int get debugOwnedReferenceCount => _ownedReferences.length;

  /// Exercises bridge-result ownership without requiring native evaluation.
  @visibleForTesting
  dynamic debugOwnResult(dynamic result) {
    _checkActive();
    return _trackOwnedResult(result, _pendingResults, _engine);
  }

  static JsPoolEngine _newComputeWorker(Uint8List script) =>
      IsolateJsEngine(script, entryPoint: runJsComputeWorker);

  Future<dynamic> _compute(String function, List<dynamic> args) {
    _checkActive();
    final script = _computeScript;
    if (script == null) {
      throw StateError('JS compute script is not initialized');
    }
    final pool = _computePool ??= JSPool.create(
      loadJsInit: () async => script,
      createEngine: _createComputeWorker,
    );
    return pool.execute(function, args);
  }

  void _closeComputePool() {
    final pool = _computePool;
    _computePool = null;
    if (pool == null) return;
    // Keep failed pools with their original owner and retain every close result.
    _computeClosures[pool] = Future<void>.sync(pool.close).catchError((
      Object error,
      StackTrace stack,
    ) {
      _shutdownFailures.add((
        resource: 'JS compute pool',
        error: error,
        stack: stack,
      ));
    });
  }

  Future<void> _drainComputePools() async {
    await Future.wait(_computeClosures.values.toList());
    final failures = _shutdownFailures.where(
      (failure) => failure.resource == 'JS compute pool',
    );
    if (failures.isNotEmpty) throw JsResourceReleaseFailure(failures);
  }

  static Dio _newHttpClient() => AppDio(
    BaseOptions(
      responseType: ResponseType.plain,
      validateStatus: (status) => true,
    ),
  );

  static Future<Uint8List> _readInitScript() async {
    final cached = _jsInitCache;
    if (cached != null) return cached;
    final buffer = await rootBundle.load('assets/init.js');
    return buffer.buffer.asUint8List();
  }

  void _checkActive() {
    if (_disposed) throw StateError('JS engine is disposed');
  }

  Object? handleHtmlCallback(Map<String, dynamic> data) {
    _checkActive();
    return _htmlDocuments.handleMessage(data);
  }

  @override
  Future<void> init() {
    if (_disposed) return Future.error(StateError('JS engine is disposed'));
    return super.init();
  }

  FlutterQjs? _engine;
  final _callbackScopes = <JsCallbackScope>{};

  bool _closed = true;

  Dio? _dio;

  static JsSourceDataBridge? _sourceDataBridge;

  JsUiMessageHandler? _uiMessageHandler;

  static void configureSourceDataBridge(JsSourceDataBridge? bridge) {
    _sourceDataBridge = bridge;
  }

  /// Binds this runtime once, so another application's UI cannot replace it.
  void bindUiMessageHandler(JsUiMessageHandler handler) {
    _checkActive();
    final previous = _uiMessageHandler;
    if (previous != null && !identical(previous, handler)) {
      throw StateError('JavaScript UI handler is already bound');
    }
    _uiMessageHandler = handler;
  }

  JsSourceDataBridge get _sourceBridge =>
      _sourceDataBridge ??
      (throw OperationFailure.message(
        "JS source data bridge is not configured.",
      ));

  JsUiMessageHandler get _uiMessageBridge =>
      _uiMessageHandler ??
      (throw OperationFailure.message(
        "JS UI message handler is not configured.",
      ));

  void resetDio() {
    _checkActive();
    final replacement = _createHttpClient();
    final previous = _dio;
    _dio = replacement;
    // Let already accepted requests finish against the previous settings.
    if (previous != null) {
      _retiredClients.add(previous);
      try {
        previous.close();
      } catch (error, stack) {
        _shutdownFailures.add((
          resource: 'retired HTTP client',
          error: error,
          stack: stack,
        ));
        rethrow;
      } finally {
        final adapter = previous.httpClientAdapter;
        if (adapter is RHttpAdapter) {
          _drainAdapter(adapter).then((_) {
            if (!_failedAdapterDrains.contains(adapter)) {
              _retiredClients.remove(previous);
            }
          });
        }
      }
    }
  }

  static Uint8List? _jsInitCache;

  static void cacheJsInit(Uint8List jsInit) {
    _jsInitCache = jsInit;
  }

  @override
  @protected
  Future<void> doInit() async {
    if (!_closed) {
      return;
    }
    try {
      if (_computeClosures.isNotEmpty) await _drainComputePools();
      if (App.isInitialized) {
        await SingleInstanceCookieJar.createInstance(
          directory: App.isWindows ? App.dataPath : null,
        );
      }
      _checkActive();
      _dio ??= _createHttpClient();
      _closed = false;
      _engine = FlutterQjs(
        hostPromiseRejectionHandler: _handleUnhandledPromiseRejection,
      );
      final nativeEngine = _engine!;
      _engine!.dispatch();
      var setGlobalFunc = _engine!.evaluate(
        "(key, value) => { this[key] = value; }",
      );
      try {
        (setGlobalFunc as JSInvokable)([
          "sendMessage",
          (dynamic message) => _messageReceiver(nativeEngine, message),
        ]);
        setGlobalFunc(["appVersion", App.version]);
      } finally {
        (setGlobalFunc as JSInvokable).free();
      }
      final jsInit = await _loadInitScript();
      _checkActive();
      _computeScript = Uint8List.fromList(jsInit);
      _engine!.evaluate(utf8.decode(_computeScript!), name: "<init>");
    } catch (e, s) {
      try {
        _releaseResources();
      } on JsResourceReleaseFailure {
        // Synchronous release already recorded the failures. Compute cleanup
        // must still finish before failed initialization returns to its owner.
      } catch (cleanupError, cleanupStack) {
        _shutdownFailures.add((
          resource: 'initialization cleanup',
          error: cleanupError,
          stack: cleanupStack,
        ));
      }
      await Future.wait(_computeClosures.values.toList());
      if (_shutdownFailures.isNotEmpty) {
        Error.throwWithStackTrace(
          JsEngineInitializationFailure(
            e,
            JsResourceReleaseFailure(_shutdownFailures),
          ),
          s,
        );
      }
      Log.error('JS Engine', 'JS Engine Init Error:\n$e\n$s');
      rethrow;
    }
  }

  dynamic runCode(String js, [String? name]) {
    _checkActive();
    return _trackResult(_engine!.evaluate(js, name: name), _pendingResults);
  }

  /// Transfers every result reference to this runtime while preserving the
  /// JSRef/JSInvokable API. Results of later callback calls keep this owner,
  /// including references nested in returned maps, lists, or rejected values.
  dynamic runOwnedCode(String js, [String? name]) {
    _checkActive();
    final nativeEngine = _engine;
    if (nativeEngine == null || _closed) {
      throw JsDisposedError('JavaScript runtime is not available');
    }
    final dynamic result;
    try {
      result = nativeEngine.evaluate(js, name: name);
    } catch (error, stack) {
      Error.throwWithStackTrace(
        _ownResult(error, _pendingResults, nativeEngine) as Object,
        stack,
      );
    }
    return _trackOwnedResult(result, _pendingResults, nativeEngine);
  }

  bool _ownsRuntime(FlutterQjs? nativeEngine) =>
      !_disposed &&
      identical(_engine, nativeEngine) &&
      (nativeEngine == null || !_closed);

  Future<dynamic> runReadCode(String js, [String? name]) =>
      _runReadCode(js, name, waitForCompletion: false);

  /// Executes once and lends the completed result to a synchronous consumer.
  /// The consumer returns detached Dart data; result/error references are
  /// released before completion. Unlike reads, accepted actions are not
  /// retried or converted to cancellation after their Promise has completed.
  Future<T> runCodeToCompletion<T>(
    String js, {
    required T Function(dynamic result) consume,
    String? name,
  }) async => await _consumeCodeResult(js, name, consume) as T;

  /// Joins the original Promise and lends its result to a synchronous consumer.
  /// The consumer must return detached Dart data: all native result/error
  /// references are released before completion, including after cancellation.
  Future<T> runReadCodeToCompletion<T>(
    String js, {
    required T Function(dynamic result) consume,
    String? name,
  }) async =>
      await _runReadCode(js, name, waitForCompletion: true, consume: consume)
          as T;

  Future<dynamic> _consumeCodeResult(
    String js,
    String? name,
    dynamic Function(dynamic result) consume, {
    RequestScope? scope,
    String operation = 'source call',
  }) async {
    Object? result;
    Object? failure;
    StackTrace? failureStack;
    try {
      result = await runOwnedCode(js, name);
      scope?.check();
      return consume(result);
    } catch (error, stack) {
      failure = error;
      failureStack = stack;
      rethrow;
    } finally {
      try {
        _releaseJsResultReferences([result, failure]);
      } on JsResourceReleaseFailure catch (cleanup) {
        if (failure == null) rethrow;
        throw JsResourceReleaseFailure([
          (resource: operation, error: failure, stack: failureStack!),
          ...cleanup.failures,
        ]);
      }
    }
  }

  Future<dynamic> _runReadCode(
    String js,
    String? name, {
    required bool waitForCompletion,
    dynamic Function(dynamic result)? consume,
  }) async {
    const maxRetries = 2;
    final scope = RequestScope.current;
    for (var retry = 0; ; retry++) {
      try {
        scope?.check();
        if (waitForCompletion) {
          return scope == null
              ? await _consumeCodeResult(
                  js,
                  name,
                  consume!,
                  operation: 'source read',
                )
              : await scope.runToCompletion(
                  () => _consumeCodeResult(
                    js,
                    name,
                    consume!,
                    scope: scope,
                    operation: 'source read',
                  ),
                );
        }
        return scope == null
            ? await runCode(js, name)
            : await scope.run(() => runCode(js, name));
      } catch (error) {
        if (waitForCompletion &&
            (scope?.isCancelled == true || error is JsResourceReleaseFailure)) {
          rethrow;
        }
        scope?.check();
        if (retry >= maxRetries || !_isRetryableReadError(error)) {
          rethrow;
        }
        Log.warning(
          'JS Engine',
          'Retrying a read-only source call after a transient failure '
              '(${retry + 1}/$maxRetries): $error',
        );
        NetworkCacheManager().clear();
        final delay = Duration(milliseconds: 200 * (retry + 1));
        if (scope == null) {
          await Future.delayed(delay);
        } else {
          await scope.wait(delay);
        }
      }
    }
  }

  @visibleForTesting
  static bool debugIsRetryableReadError(Object error) {
    return _isRetryableReadError(error);
  }

  /// Join actual bridge HTTP operations and native cleanup after invalidating
  /// JS callbacks. A logical disposed/cancelled result does not prove idle.
  Future<void> closeAndWait() {
    final closing = _closeFuture;
    if (closing != null) return closing;
    final completion = Completer<void>();
    _closeFuture = completion.future;
    try {
      dispose();
    } on JsResourceReleaseFailure {
      // Synchronous disposal recorded each failure; drain the other resources.
    } catch (error, stack) {
      _shutdownFailures.add((resource: 'dispose', error: error, stack: stack));
    }
    _finishClose().then(completion.complete, onError: completion.completeError);
    return completion.future;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (identical(_cache, this)) _cache = null;
    _releaseResources();
  }
}
