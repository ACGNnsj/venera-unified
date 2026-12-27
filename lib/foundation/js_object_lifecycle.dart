part of 'js_engine.dart';

extension _JsEngineLifecycle on JsEngine {
  dynamic _unwrapInvocationGraph(dynamic value, FlutterQjs? nativeEngine) {
    final copies = Map<Object, dynamic>.identity();
    dynamic copy(dynamic current) {
      if (current == null) return null;
      if (copies.containsKey(current)) return copies[current];
      if (current is _OwnedJsReference) {
        if (!identical(current.owner, this) ||
            !identical(current.nativeEngine, nativeEngine)) {
          throw StateError('JavaScript argument belongs to another runtime');
        }
        current.checkActive();
        // Passing the public wrapper to flutter_qjs would create a new Dart
        // callback bridge instead of passing the original JavaScript value.
        return current._reference!;
      }
      if (current is TypedData || current is List<int>) return current;
      if (current is Map) {
        final Map<dynamic, dynamic> result = current is Map<String, dynamic>
            ? <String, dynamic>{}
            : <dynamic, dynamic>{};
        copies[current] = result;
        for (final entry in current.entries) {
          result[copy(entry.key)] = copy(entry.value);
        }
        return result;
      }
      if (current is List) {
        final result = <dynamic>[];
        copies[current] = result;
        for (final child in current) {
          result.add(copy(child));
        }
        return result;
      }
      return current;
    }

    return copy(value);
  }

  dynamic _ownResult(
    dynamic value,
    Set<Completer<dynamic>> pending,
    FlutterQjs? nativeEngine,
  ) {
    if (!_ownsRuntime(nativeEngine)) {
      throw JsDisposedError('JavaScript result belongs to a closed runtime');
    }
    final copies = Map<Object, dynamic>.identity();
    dynamic copy(dynamic current) {
      if (current == null) return null;
      if (copies.containsKey(current)) return copies[current];
      if (current is _OwnedJsReference) {
        if (!identical(current.owner, this) ||
            !identical(current.nativeEngine, nativeEngine)) {
          throw StateError('JavaScript reference belongs to another runtime');
        }
        current.checkActive();
        return current;
      }
      if (current is JSRef) {
        final previous = _ownedByRawReference[current];
        if (previous != null) {
          previous.checkActive();
          if (!identical(previous.nativeEngine, nativeEngine)) {
            throw JsDisposedError(
              'JavaScript reference belongs to an old runtime',
            );
          }
          return previous;
        }
        final owned = current is JSInvokable
            ? _OwnedJsInvokable(this, nativeEngine, current)
            : _OwnedJsReference(this, nativeEngine, current);
        _ownedByRawReference[current] = owned;
        _ownedReferences.add(owned);
        return owned;
      }
      if (current is Future) {
        final tracked = _trackOwnedResult(current, pending, nativeEngine);
        copies[current] = tracked;
        return tracked;
      }
      if (current is TypedData || current is List<int>) return current;
      if (current is Map) {
        final Map<dynamic, dynamic> result = current is Map<String, dynamic>
            ? <String, dynamic>{}
            : <dynamic, dynamic>{};
        copies[current] = result;
        for (final entry in current.entries) {
          result[copy(entry.key)] = copy(entry.value);
        }
        return result;
      }
      if (current is List) {
        final result = <dynamic>[];
        copies[current] = result;
        for (final child in current) {
          result.add(copy(child));
        }
        return result;
      }
      return current;
    }

    return copy(value);
  }

  dynamic _trackOwnedResult(
    dynamic result,
    Set<Completer<dynamic>> pending,
    FlutterQjs? nativeEngine,
  ) {
    if (result is! Future) return _ownResult(result, pending, nativeEngine);
    final scope = RequestScope.current;
    final completion = Completer<dynamic>();
    pending.add(completion);
    unawaited(completion.future.then<void>((_) {}, onError: (Object _) {}));
    void settle(dynamic value, StackTrace? failureStack) {
      pending.remove(completion);
      if (completion.isCompleted) {
        // The native bridge may deliver after a callback has been released.
        // Its runtime still owns any references until the runtime itself closes.
        if (_ownsRuntime(nativeEngine)) {
          try {
            _releaseJsResultReferences(value);
          } catch (error, stack) {
            _reportBridgeDiagnostic(
              error,
              stack,
              'late JavaScript result cleanup',
            );
          }
        }
        return;
      }
      try {
        // Register native references before making completion visible. A
        // separate .then(adopt) leaves a microtask where close can miss them.
        final owned = _ownResult(value, pending, nativeEngine);
        if (failureStack == null) {
          completion.complete(owned);
        } else {
          final error = owned as Object;
          completion.completeError(
            scope?.normalizeCancellation(error) ?? error,
            failureStack,
          );
        }
      } catch (error, stack) {
        completion.completeError(error, stack);
      }
    }

    unawaited(
      result.then<void>(
        (value) => settle(value, null),
        onError: (Object error, StackTrace stack) => settle(error, stack),
      ),
    );
    return completion.future;
  }

  void _handleUnhandledPromiseRejection(dynamic reason) {
    try {
      Log.error('JS Engine', 'Unhandled promise rejection: $reason');
    } catch (error, stack) {
      _reportBridgeDiagnostic(error, stack, 'JavaScript rejection logging');
    } finally {
      // QuickJS constructs a separate Dart graph for this diagnostic callback.
      // Merely printing it leaks its independently duplicated native wrappers.
      try {
        _releaseJsResultReferences(reason);
      } catch (error, stack) {
        _reportBridgeDiagnostic(error, stack, 'JavaScript rejection cleanup');
      }
    }
  }

  void _reportBridgeDiagnostic(Object error, StackTrace stack, String library) {
    try {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack, library: library),
      );
    } catch (_) {
      // Diagnostics must not escape into the native bridge or skip cleanup.
    }
  }

  dynamic _trackResult(dynamic result, Set<Completer<dynamic>> pending) {
    if (result is! Future) return result;
    final nativeEngine = _engine;
    final completion = Completer<dynamic>();
    pending.add(completion);
    // Match the native bridge: ignored Promises do not emit uncaught errors,
    // while callers awaiting the returned Future still observe their failure.
    unawaited(completion.future.then<void>((_) {}, onError: (Object _) {}));
    void discard(dynamic value) {
      // A closed scope can receive a late native result while its engine lives.
      // Never free old native references through a replacement runtime.
      if (!_closed && identical(_engine, nativeEngine)) {
        JSRef.freeRecursive(value);
      }
    }

    result.then<void>(
      (value) {
        pending.remove(completion);
        if (completion.isCompleted) {
          discard(value);
        } else {
          completion.complete(value);
        }
      },
      onError: (Object error, StackTrace stack) {
        pending.remove(completion);
        if (completion.isCompleted) {
          discard(error);
        } else {
          completion.completeError(error, stack);
        }
      },
    );
    return completion.future;
  }

  void _failPendingResults(Set<Completer<dynamic>> pending, String message) {
    for (final completion in pending) {
      completion.completeError(JsDisposedError(message));
    }
    pending.clear();
  }

  Future<void> _consumeCallbackResult(
    JSInvokable function,
    List<dynamic> arguments,
    void Function(dynamic result) consume, {
    void Function(dynamic result, StackTrace? rejectionStack)? consumeImmediate,
  }) {
    _checkActive();
    final nativeEngine = _engine;
    final invocation = _JsCallbackInvocation(this, nativeEngine, consume);
    _callbackInvocations.add(invocation);
    // A callback can synchronously reenter shutdown through a Dart bridge.
    // Keep its native stack alive until invocation and lease release return.
    final frame = Completer<void>();
    final bridges = nativeEngine == null
        ? null
        : _bridgeDrains.putIfAbsent(nativeEngine, () => {});
    bridges?.add(frame.future);
    JSInvokable? lease;
    Object? result;
    StackTrace? rejectionStack;
    try {
      try {
        final call =
            _unwrapInvocationGraph([function, arguments], nativeEngine) as List;
        final raw = call[0] as JSInvokable;
        raw.dup();
        lease = raw;
        // Invoke the original function directly. Calling an owned wrapper here
        // would add a logical cancellation waiter ahead of actual completion.
        result = raw.invoke(call[1] as List);
      } catch (error, stack) {
        result = error;
        rejectionStack = stack;
      } finally {
        try {
          lease?.free();
        } catch (error, stack) {
          invocation.cleanupFailures.add((
            resource: 'callback invocation lease',
            error: error,
            stack: stack,
          ));
        }
      }
      if (consumeImmediate != null) {
        invocation.inspectImmediate(result, rejectionStack, consumeImmediate);
      }
      if (rejectionStack != null || result is! Future) {
        invocation.settle(result, rejectionStack);
      } else {
        unawaited(
          result.then<void>(
            (value) => invocation.settle(value, null),
            onError: (Object error, StackTrace stack) =>
                invocation.settle(error, stack),
          ),
        );
      }
    } finally {
      // Immediate conversion may itself reenter shutdown. Keep the original
      // runtime alive until conversion, adoption and Promise observation end.
      bridges?.remove(frame.future);
      frame.complete();
    }
    return invocation.result;
  }

  void _releaseResources() {
    _htmlDocuments.clear();
    for (final entry in _delays.entries) {
      entry.key.cancel();
      entry.value.completeError(JsDisposedError('JavaScript timer is closed'));
    }
    _delays.clear();
    for (final scope in _httpScopes.toList()) {
      scope.cancel();
    }
    _failPendingResults(_pendingResults, 'JS engine is disposed');
    final scopes = _callbackScopes.toList();
    final ownedReferences = _ownedReferences.toList();
    _closed = true;
    _closeComputePool();
    final engine = _engine;
    if (engine != null) {
      for (final delivery in _bridgeResults[engine] ?? <Completer<dynamic>>{}) {
        if (!delivery.isCompleted) {
          delivery.completeError(
            JsDisposedError('JavaScript bridge is closed'),
          );
        }
      }
    }
    final client = _dio;
    final temporaryClients = _temporaryClients.toList();
    final retiredClients = _retiredClients.toList();
    _engine = null;
    _dio = null;
    _temporaryClients.clear();
    _retiredClients.clear();
    final clients = [?client, ...temporaryClients, ...retiredClients];
    final adapters = [
      for (final client in clients)
        if (client.httpClientAdapter case final RHttpAdapter adapter) adapter,
    ];
    try {
      _releaseJsResources([
        for (final reference in ownedReferences)
          (name: 'owned result reference', release: reference.destroy),
        for (final scope in scopes)
          (name: 'callback scope', release: scope.dispose),
        if (engine != null)
          (name: 'runtime', release: () => _releaseNative(engine)),
        if (client != null)
          (name: 'HTTP client', release: () => client.close(force: true)),
        for (final temporary in temporaryClients)
          (
            name: 'temporary HTTP client',
            release: () => temporary.close(force: true),
          ),
        for (final retired in retiredClients)
          (
            name: 'retired HTTP client',
            release: () => retired.close(force: true),
          ),
      ]);
    } on JsResourceReleaseFailure catch (error) {
      _shutdownFailures.addAll(error.failures);
      rethrow;
    } finally {
      for (final adapter in adapters) {
        unawaited(_drainAdapter(adapter));
      }
    }
  }

  void _releaseNative(FlutterQjs engine) {
    void release() {
      _bridgeDrains.remove(engine);
      _bridgeResults.remove(engine);
      Object? failure;
      StackTrace? failureStack;
      try {
        _releaseJsResources([
          (name: 'runtime', release: engine.close),
          (name: 'runtime port', release: engine.port.close),
        ]);
      } catch (error, stack) {
        failure = error;
        failureStack = stack;
        rethrow;
      } finally {
        for (final invocation in _callbackInvocations.toList()) {
          if (identical(invocation.nativeEngine, engine)) {
            invocation.runtimeClosed(failure, failureStack);
          }
        }
      }
    }

    final bridges = _bridgeDrains[engine];
    if (bridges == null || bridges.isEmpty) {
      release();
      return;
    }
    late final Future<void> settled;
    settled = Future<void>(() async {
      while (bridges.isNotEmpty) {
        await Future.wait(bridges.toList());
      }
      try {
        release();
      } on JsResourceReleaseFailure catch (error) {
        _shutdownFailures.addAll(error.failures);
      } finally {
        _nativeReleases.remove(settled);
      }
    });
    _nativeReleases.add(settled);
  }

  Future<void> _drainAdapter(RHttpAdapter adapter) =>
      _adapterDrains.putIfAbsent(adapter, () async {
        try {
          await adapter.waitForIdle();
        } catch (error, stack) {
          _failedAdapterDrains.add(adapter);
          _shutdownFailures.add((
            resource: 'native HTTP requests',
            error: error,
            stack: stack,
          ));
        }
      });

  Future<void> _finishClose() async {
    if (initializationState == InitializationState.initializing) {
      try {
        await ensureInit();
      } catch (_) {
        // Initialization has its own result; cleanup errors are retained below.
      }
    }
    while (_pendingHttp.isNotEmpty) {
      await Future.wait(_pendingHttp.toList());
    }
    while (_nativeReleases.isNotEmpty) {
      await Future.wait(_nativeReleases.toList());
    }
    while (_callbackInvocations.isNotEmpty) {
      await Future.wait(
        _callbackInvocations.map((call) => call.settled).toList(),
      );
    }
    await Future.wait(_adapterDrains.values.toList());
    await Future.wait(_computeClosures.values.toList());
    if (_shutdownFailures.isNotEmpty) {
      throw JsResourceReleaseFailure(_shutdownFailures);
    }
  }
}
