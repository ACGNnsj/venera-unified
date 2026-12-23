part of 'js_engine.dart';

void _releaseJsResources(
  Iterable<({String name, void Function() release})> resources,
) {
  final failures = <({String resource, Object error, StackTrace stack})>[];
  for (final resource in resources) {
    try {
      resource.release();
    } catch (error, stack) {
      failures.add((resource: resource.name, error: error, stack: stack));
    }
  }
  if (failures.isNotEmpty) throw JsResourceReleaseFailure(failures);
}

void _visitJsResultGraph(
  Object? value,
  Set<Object> visited,
  void Function(JSRef) onReference, {
  void Function(Future<dynamic>)? onFuture,
}) {
  void visit(Object? current) {
    if (current == null || !visited.add(current)) return;
    if (current is JSRef) {
      onReference(current);
    } else if (current is Future) {
      onFuture?.call(current);
    } else if (current is Map) {
      for (final entry in current.entries.toList()) {
        visit(entry.key);
        visit(entry.value);
      }
    } else if (current is List && current is! TypedData) {
      for (final child in current.toList()) {
        visit(child);
      }
    }
  }

  visit(value);
}

/// A bridge result owns each distinct Dart reference once. The bridge may
/// produce several independently duplicated wrappers for the same JS function.
void _releaseJsResultReferences(Object? value) {
  final references = <JSRef>[];
  _visitJsResultGraph(value, Set<Object>.identity(), references.add);
  _releaseJsResources([
    for (final reference in references)
      (name: 'result reference', release: reference.free),
  ]);
}

/// Release a rejected result that no consumer will receive. Each distinct
/// native wrapper is released once, including aliases in a result graph.
void discardJsResult(Object? value) => _releaseJsResultReferences(value);

/// Ordinary calls retain their existing synchronous/Future result contract.
/// Supplying [consume] instead joins this invocation's actual top-level Promise
/// and lends its result to a synchronous consumer, releasing the result/error
/// graph before the returned `Future<void>` completes. Scope disposal does not
/// finish an accepted consuming call; native runtime termination does.
/// Descendant Promises and unreturned work are not joined by this contract.
typedef JsCallback =
    dynamic Function(
      List<dynamic> arguments, {
      void Function(dynamic result)? consume,
    });

/// Borrows the immediate success/rejection before its references are released.
/// A Promise is represented by a `Future<dynamic>` completion marker with no
/// native result. The returned Future joins the actual top-level invocation
/// and cleanup independently of scope disposal. The consumer runs only once.
typedef JsImmediateCallback =
    Future<void> Function(
      List<dynamic> arguments,
      void Function(dynamic result, StackTrace? rejectionStack) consume,
    );

/// Invoke an action once and release its unused result. Plain Dart callbacks
/// are also supported; scoped native callbacks provide their completion bridge.
Future<void> invokeJsCallbackToCompletion(
  dynamic Function(List<dynamic>) callback,
  List<dynamic> arguments,
) async {
  if (callback is JsCallback) {
    await callback(arguments, consume: (_) {});
    return;
  }
  Object? result;
  Object? failure;
  StackTrace? failureStack;
  try {
    result = await callback(arguments);
  } catch (error, stack) {
    failure = error;
    failureStack = stack;
    rethrow;
  } finally {
    try {
      discardJsResult([result, failure]);
    } on JsResourceReleaseFailure catch (cleanup) {
      if (failure == null) rethrow;
      throw JsResourceReleaseFailure([
        (resource: 'callback', error: failure, stack: failureStack!),
        ...cleanup.failures,
      ]);
    }
  }
}

/// Observe every Future reachable from a result graph whose synchronous
/// references have already been discarded. Release newly arriving references
/// once across all descendant graphs, including rejected values and map keys.
/// This never cancels a Future or closes its runtime; the returned Future joins
/// actual descendant settlement and retains rejection/cleanup diagnostics.
Future<void> drainJsResultDescendants(Object? value) =>
    _JsResultDescendantDrain().start(value);

class _JsResultDescendantDrain {
  final _visited = Set<Object>.identity();
  final _done = Completer<void>();
  final _failures = <({String resource, Object error, StackTrace stack})>[];
  int _pending = 0;
  bool _collecting = true;

  Future<void> start(Object? value) {
    final futures = <Future<dynamic>>[];
    try {
      // Seed references already handled by synchronous discard so aliases in
      // a later Promise value cannot free them again, even after a failed free.
      _visitJsResultGraph(value, _visited, (_) {}, onFuture: futures.add);
    } catch (error, stack) {
      _failures.add((
        resource: 'result graph scan',
        error: error,
        stack: stack,
      ));
    }
    // Seed the entire root before subscribing: a synchronous Future may yield
    // a reference that appears later in the already-discarded root graph.
    for (final future in futures) {
      _observe(future);
    }
    _collecting = false;
    _completeIfIdle();
    return _done.future;
  }

  void _observe(Future<dynamic> future) {
    _pending++;
    try {
      unawaited(
        future.then<void>(
          (value) => _settle(value, null),
          onError: (Object error, StackTrace stack) => _settle(error, stack),
        ),
      );
    } catch (error, stack) {
      _pending--;
      _failures.add((
        resource: 'Promise subscription',
        error: error,
        stack: stack,
      ));
    }
  }

  void _settle(Object? value, StackTrace? rejectionStack) {
    if (rejectionStack != null) {
      _failures.add((
        resource: 'nested Promise',
        error: value!,
        stack: rejectionStack,
      ));
    }
    final references = <JSRef>[];
    try {
      _visitJsResultGraph(value, _visited, references.add, onFuture: _observe);
    } catch (error, stack) {
      _failures.add((
        resource: 'nested result scan',
        error: error,
        stack: stack,
      ));
    }
    try {
      _releaseJsResources([
        for (final reference in references)
          (name: 'nested result reference', release: reference.free),
      ]);
    } on JsResourceReleaseFailure catch (error) {
      _failures.addAll(error.failures);
    }
    _pending--;
    _completeIfIdle();
  }

  void _completeIfIdle() {
    if (_collecting || _pending != 0 || _done.isCompleted) return;
    if (_failures.isEmpty) {
      _done.complete();
    } else {
      _done.completeError(JsResourceReleaseFailure(_failures));
    }
  }
}

/// One consuming call, independent of its snapshot scope's logical waiters.
class _JsCallbackInvocation {
  _JsCallbackInvocation(this.owner, this.nativeEngine, this.consume);
  final JsEngine owner;
  final FlutterQjs? nativeEngine;
  final void Function(dynamic result) consume;
  final _requestScope = RequestScope.current;
  final _completion = Completer<void>();
  final cleanupFailures =
      <({String resource, Object error, StackTrace stack})>[];
  ({Object error, StackTrace stack})? _immediateFailure;
  bool _settling = false;
  late final Future<void> settled = result.then<void>(
    (_) {},
    onError: (Object _) {},
  );
  Future<void> get result => _completion.future;

  void inspectImmediate(
    Object? raw,
    StackTrace? rejectionStack,
    void Function(dynamic result, StackTrace? rejectionStack) inspect,
  ) {
    Object? value = raw;
    var stack = rejectionStack;
    if (stack == null && !owner._ownsRuntime(nativeEngine)) {
      value = JsDisposedError('JavaScript callback runtime is closed');
      stack = StackTrace.current;
    }
    if (cleanupFailures.isNotEmpty) {
      value = JsResourceReleaseFailure([
        if (stack != null) (resource: 'callback', error: value!, stack: stack),
        ...cleanupFailures,
      ]);
      stack ??= cleanupFailures.first.stack;
    }
    if (stack == null && raw is Future) {
      // Match ordinary scoped Future<dynamic> string conversion without
      // lending native values that would outlive this synchronous consumer.
      final marker = result.then<dynamic>((_) => null);
      marker.ignore();
      value = marker;
    }
    try {
      inspect(value, stack);
    } catch (error, stack) {
      _immediateFailure = (error: error, stack: stack);
    }
  }

  void settle(Object? raw, StackTrace? rejectionStack) {
    if (_completion.isCompleted) return; // The original native runtime ended.
    _settling = true;
    Object? borrowed = raw;
    Object? failure;
    StackTrace? failureStack;
    try {
      if (owner._ownsRuntime(nativeEngine)) {
        borrowed = owner._ownResult(raw, owner._pendingResults, nativeEngine);
        final immediate = _immediateFailure;
        if (immediate != null) {
          _immediateFailure = (
            error:
                owner._ownResult(
                      immediate.error,
                      owner._pendingResults,
                      nativeEngine,
                    )
                    as Object,
            stack: immediate.stack,
          );
        }
      }
      if (rejectionStack != null) {
        Error.throwWithStackTrace(
          _requestScope?.normalizeCancellation(borrowed!) ?? borrowed!,
          rejectionStack,
        );
      }
      if (!owner._ownsRuntime(nativeEngine)) {
        throw JsDisposedError('JavaScript callback runtime is closed');
      }
      consume(borrowed);
    } catch (error, stack) {
      failure = error;
      failureStack = stack;
    } finally {
      try {
        discardJsResult([borrowed, failure, _immediateFailure?.error]);
      } catch (error, stack) {
        if (error is JsResourceReleaseFailure) {
          cleanupFailures.addAll(error.failures);
        } else {
          cleanupFailures.add((
            resource: 'callback result cleanup',
            error: error,
            stack: stack,
          ));
        }
      }
      owner._shutdownFailures.addAll(cleanupFailures);
      _finish(failure, failureStack);
    }
  }

  void runtimeClosed(Object? failure, StackTrace? stack) {
    if (_completion.isCompleted || _settling) return;
    if (failure != null) {
      cleanupFailures.add((
        resource: 'callback runtime',
        error: failure,
        stack: stack!,
      ));
    }
    _finish(
      JsDisposedError('JavaScript callback runtime is closed'),
      StackTrace.current,
    );
  }

  void _finish(Object? failure, StackTrace? stack) {
    owner._callbackInvocations.remove(this);
    // Observe ignored results without changing the Future seen by its caller.
    unawaited(settled);
    final immediate = _immediateFailure;
    if (cleanupFailures.isNotEmpty || (failure != null && immediate != null)) {
      _completion.completeError(
        JsResourceReleaseFailure([
          if (failure != null)
            (resource: 'callback', error: failure, stack: stack!),
          if (immediate != null)
            (
              resource: 'immediate callback consumer',
              error: immediate.error,
              stack: immediate.stack,
            ),
          ...cleanupFailures,
        ]),
        stack,
      );
    } else if (failure != null) {
      _completion.completeError(failure, stack);
    } else if (immediate != null) {
      _completion.completeError(immediate.error, immediate.stack);
    } else {
      _completion.complete();
    }
  }
}

/// The Dart reference count belongs to callers; runtime shutdown can still
/// destroy the adopted native reference regardless of outstanding dup calls.
class _OwnedJsReference extends JSRef {
  _OwnedJsReference(this.owner, this.nativeEngine, JSRef? reference)
    : _reference = reference;

  final JsEngine owner;
  final FlutterQjs? nativeEngine;
  JSRef? _reference;
  final _pendingResults = <Completer<dynamic>>{};

  void checkActive() {
    if (_reference == null || !owner._ownsRuntime(nativeEngine)) {
      throw JsDisposedError('JavaScript reference has been released');
    }
  }

  @override
  void dup() {
    checkActive();
    super.dup();
  }

  @override
  void destroy() {
    final reference = _reference;
    if (reference == null) return;
    _reference = null;
    owner._ownedReferences.remove(this);
    _releaseJsResources([
      (
        name: 'pending callback results',
        release: () => owner._failPendingResults(
          _pendingResults,
          'JavaScript callback has been released',
        ),
      ),
      (name: 'native reference', release: reference.free),
    ]);
  }
}

class _OwnedJsInvokable extends _OwnedJsReference implements JSInvokable {
  _OwnedJsInvokable(
    super.owner,
    super.nativeEngine,
    JSInvokable super.reference,
  );

  @override
  dynamic invoke(List args, [dynamic thisVal]) {
    checkActive();
    // Both graphs share one identity map so argument/receiver aliases survive.
    final invocation =
        owner._unwrapInvocationGraph([args, thisVal], nativeEngine) as List;
    final dynamic result;
    try {
      result = (_reference! as JSInvokable).invoke(
        invocation[0] as List,
        invocation[1],
      );
    } catch (error, stack) {
      Error.throwWithStackTrace(
        owner._ownResult(error, _pendingResults, nativeEngine) as Object,
        stack,
      );
    }
    return owner._trackOwnedResult(result, _pendingResults, nativeEngine);
  }

  @override
  dynamic call(List args, [dynamic thisVal]) => invoke(args, thisVal);
}

bool _isRetryableReadError(Object error) {
  final message = error.toString().toLowerCase();
  final isJsonParseFailure =
      (message.contains('syntaxerror') || message.contains('syntax error')) &&
      (message.contains('json') ||
          message.contains('unexpected token') ||
          message.contains('unexpected end'));
  if (isJsonParseFailure) {
    return true;
  }

  const transientNetworkFailures = [
    'connection timeout',
    'connection timed out',
    'receive timeout',
    'send timeout',
    'connection reset',
    'connection closed',
    'connection aborted',
    'connection terminated',
    'failed host lookup',
    'temporary failure in name resolution',
    'unexpected end of file',
    'unexpected eof',
    'response ended prematurely',
    'stream was reset',
    'http2',
    'http/2',
  ];
  return transientNetworkFailures.any(message.contains);
}

/// Explicit ownership for native callbacks retained beyond one evaluation.
/// Scopes are released by their owner, or before their engine closes.
class JsCallbackScope {
  JsCallbackScope({JsEngine? engine})
    : _engine = engine ?? JsEngine(),
      _parent = null {
    _engine._callbackScopes.add(this);
  }
  JsCallbackScope._child(JsEngine engine, JsCallbackScope? parent)
    : _engine = engine,
      _parent = parent;
  final JsEngine _engine;
  final JsCallbackScope? _parent;
  final _children = <JsCallbackScope>{};

  void checkActive() {
    if (_disposed) throw JsDisposedError('JavaScript callback scope is closed');
  }

  JsCallbackScope fork() {
    if (_disposed) throw StateError('JavaScript callback scope is closed');
    final child = JsCallbackScope._child(_engine, this);
    _children.add(child);
    return child;
  }

  final _functions = <JSInvokable>{};
  final _pendingResults = <Completer<dynamic>>{};
  bool _disposed = false;

  void _retain(JSInvokable function) {
    if (_disposed) throw StateError('JavaScript callback scope is closed');
    if (_functions.add(function)) function.dup();
  }

  JsCallback retain(JSInvokable function) {
    _retain(function);
    return (args, {consume}) {
      if (_disposed) throw StateError('JavaScript callback scope is closed');
      if (consume != null) {
        return _engine._consumeCallbackResult(function, args, consume);
      }
      return _engine._trackResult(function(args), _pendingResults);
    };
  }

  JsImmediateCallback retainImmediate(JSInvokable function) {
    _retain(function);
    return (arguments, consume) {
      if (_disposed) throw StateError('JavaScript callback scope is closed');
      return _engine._consumeCallbackResult(
        function,
        arguments,
        (_) {},
        consumeImmediate: consume,
      );
    };
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _engine._failPendingResults(
      _pendingResults,
      'JavaScript callback scope is closed',
    );
    final children = _children.toList();
    final functions = _functions.toList();
    _parent?._children.remove(this);
    _engine._callbackScopes.remove(this);
    _children.clear();
    _functions.clear();
    _releaseJsResources([
      for (final child in children)
        (name: 'child scope', release: child.dispose),
      for (final function in functions)
        (name: 'callback', release: function.free),
    ]);
  }
}

/// Worker bootstrap belongs to the runtime; the pool owns only scheduling and ports.
void runJsComputeWorker(JsWorkerStart params) async {
  var sendPort = params.replies;
  final port = ReceivePort();
  sendPort.send(port.sendPort);
  final engine = JsEngine.create(loadInitScript: () async => params.script);
  Exception? failure;
  try {
    await engine.init();
    await for (final message in port) {
      if (message is JsWorkerStop) break;
      if (message is Task) {
        JSInvokable? jsFunc;
        dynamic result;
        try {
          final evaluated = engine.runCode(message.jsFunction);
          if (evaluated is! JSInvokable) {
            result = evaluated;
            throw Exception(
              "The provided code does not evaluate to a function.",
            );
          }
          jsFunc = evaluated;
          result = await jsFunc.invoke(message.args);
          validateJsComputeTransferValue(result, Set<Object>.identity());
          sendPort.send(TaskResult(message.id, result, null));
        } catch (e) {
          sendPort.send(TaskResult(message.id, null, e.toString()));
        } finally {
          JSRef.freeRecursive(result);
          jsFunc?.free();
        }
      }
    }
  } catch (e, s) {
    // Publishing the failure triggers the parent's forced-close path. Defer
    // it until owned resources finish cleanup so that path cannot interrupt us.
    failure = Exception("JS worker failed: $e\n$s");
  } finally {
    final errors = <String>[];
    try {
      await engine.closeAndWait();
    } catch (error) {
      errors.add('engine: $error');
    }
    port.close();
    sendPort.send(JsWorkerStopped(errors.isEmpty ? null : errors.join('; ')));
    if (failure != null) sendPort.send(failure);
    Isolate.exit();
  }
}
