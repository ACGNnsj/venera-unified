part of 'js_engine.dart';

extension _JsEngineBridge on JsEngine {
  JsSourceIdentity _sourceIdentity(Map<dynamic, dynamic> message) {
    _checkActive();
    final id = message['source_id'];
    if (id is! String || id.isEmpty) {
      throw StateError('Source data messages require an instance identity');
    }
    return JsSourceIdentity(this, id);
  }

  Object? _messageReceiver(FlutterQjs nativeEngine, dynamic message) {
    if (_disposed || _closed || !identical(nativeEngine, _engine)) {
      throw JsDisposedError('JavaScript message owner is closed');
    }
    final result = _handleMessage(message);
    if (result is Future) {
      // The bridge owns a cancellable delivery, separately from the operation
      // itself. A UI dialog may never finish after the window has frozen, while
      // HTTP and native resource completion are joined by their own owners.
      final delivery = Completer<dynamic>();
      final deliveries = _bridgeResults.putIfAbsent(nativeEngine, () => {});
      deliveries.add(delivery);
      result.then<void>(
        (value) {
          if (!delivery.isCompleted) {
            delivery.complete(value);
          } else {
            try {
              _releaseJsResultReferences(value);
            } catch (error, stack) {
              _reportBridgeDiagnostic(error, stack, 'retired bridge result');
            }
          }
        },
        onError: (Object error, StackTrace stack) {
          if (!delivery.isCompleted) delivery.completeError(error, stack);
        },
      );
      final pending = _bridgeDrains.putIfAbsent(nativeEngine, () => {});
      late final Future<void> settled;
      settled = delivery.future
          .then<void>((_) {}, onError: (Object _, StackTrace _) {})
          .then((_) async {
            // flutter_qjs converts a Dart Future using then/whenComplete to
            // invoke and free native promise resolvers. Keep this runtime live
            // through that microtask phase, including rejected Futures.
            await Future<void>.delayed(Duration.zero);
            deliveries.remove(delivery);
            pending.remove(settled);
          });
      pending.add(settled);
      return delivery.future;
    }
    return result;
  }

  Object? _handleMessage(dynamic message) {
    try {
      if (message is Map<dynamic, dynamic>) {
        if (message["method"] == null) return null;
        String method = message["method"] as String;
        switch (method) {
          case "log":
            String level = message["level"];
            Log.addLog(
              switch (level) {
                "error" => LogLevel.error,
                "warning" => LogLevel.warning,
                "info" => LogLevel.info,
                _ => LogLevel.warning,
              },
              message["title"],
              message["content"].toString(),
            );
          case 'load_data':
            String key = message["key"];
            String dataKey = message["data_key"];
            return _sourceBridge.loadData(
              _sourceIdentity(message),
              key,
              dataKey,
            );
          case 'save_data':
            String key = message["key"];
            String dataKey = message["data_key"];
            if (dataKey == 'setting') {
              throw OperationFailure.message(
                "setting is not allowed to be saved",
              );
            }
            var data = message["data"];
            _sourceBridge.saveData(
              _sourceIdentity(message),
              key,
              dataKey,
              data,
            );
          case 'delete_data':
            String key = message["key"];
            String dataKey = message["data_key"];
            _sourceBridge.deleteData(_sourceIdentity(message), key, dataKey);
          case 'http':
            return _http(Map.from(message));
          case 'html':
            return handleHtmlCallback(Map.from(message));
          case 'convert':
            return _convert(Map.from(message));
          case "random":
            return _random(
              message["min"] ?? 0,
              message["max"] ?? 1,
              message["type"],
            );
          case "cookie":
            return handleCookieCallback(Map.from(message));
          case "uuid":
            return const Uuid().v1();
          case "load_setting":
            String key = message["key"];
            String settingKey = message["setting_key"];
            return _sourceBridge.loadSetting(
              _sourceIdentity(message),
              key,
              settingKey,
            );
          case "isLogged":
            return _sourceBridge.isLogged(
              _sourceIdentity(message),
              message["key"],
            );
          // [setTimeout] polyfill in assets/init.js routes here.
          case "delay":
            return _delay(Duration(milliseconds: message["time"]));
          case "UI":
            return _uiMessageBridge.handleUIMessage(
              Map.from(message),
              engine: this,
            );
          case "getLocale":
            return appLanguage.translationKey;
          case "getPlatform":
            return Platform.operatingSystem;
          case "setClipboard":
            return Clipboard.setData(ClipboardData(text: message["text"]));
          case "getClipboard":
            return Future.sync(() async {
              var res = await Clipboard.getData(Clipboard.kTextPlain);
              return res?.text;
            });
          case "compute":
            final func = message["function"];
            final args = message["args"];
            if (func is JSInvokable) {
              func.free();
              throw OperationFailure.message("Function must be a string");
            }
            if (func is! String) {
              throw OperationFailure.message("Function must be a string");
            }
            if (args != null && args is! List) {
              throw OperationFailure.message("Args must be a list");
            }
            return _compute(func, args ?? []);
        }
      }
      return null;
    } catch (e, s) {
      Log.error("Failed to handle message: $message\n$e\n$s", "JsEngine");
      rethrow;
    }
  }

  Future<void> _delay(Duration duration) {
    final completion = Completer<void>();
    late final Timer timer;
    timer = Timer(duration, () {
      _delays.remove(timer);
      completion.complete();
    });
    _delays[timer] = completion;
    return completion.future;
  }

  Future<Map<String, dynamic>> _http(Map<String, dynamic> req) {
    final scope = RequestScope(parent: RequestScope.current);
    _httpScopes.add(scope);
    final completion = Completer<Map<String, dynamic>>();
    late final Future<void> settled;
    settled = completion.future
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          scope.dispose();
          _httpScopes.remove(scope);
          _pendingHttp.remove(settled);
        });
    _pendingHttp.add(settled);
    _performHttp(
      req,
      scope,
    ).then(completion.complete, onError: completion.completeError);
    return completion.future;
  }

  Future<Map<String, dynamic>> _performHttp(
    Map<String, dynamic> req,
    RequestScope scope,
  ) async {
    Response? response;
    String? error;
    Dio? temporaryClient;

    try {
      _checkActive();
      scope.check();
      var headers = Map<String, dynamic>.from(req["headers"] ?? {});
      var extra = Map<String, dynamic>.from(req["extra"] ?? {});
      if (headers["user-agent"] == null && headers["User-Agent"] == null) {
        headers["User-Agent"] = webUA;
      }
      var dio = _dio;
      if (headers['http_client'] == "dart:io") {
        dio = Dio(
          BaseOptions(
            responseType: ResponseType.plain,
            validateStatus: (status) => true,
          ),
        );
        temporaryClient = dio;
        _temporaryClients.add(dio);
        var proxy = await getProxy();
        _checkActive();
        scope.check();
        dio.httpClientAdapter = IOHttpClientAdapter(
          createHttpClient: () {
            return HttpClient()
              ..findProxy = (uri) => proxy == null ? "DIRECT" : "PROXY $proxy";
          },
        );
        dio.interceptors.add(
          CookieManagerSql.dynamic(() => SingleInstanceCookieJar.instance),
        );
        dio.interceptors.add(LogInterceptor());
      }
      response = await dio!.request(
        req["url"],
        cancelToken: scope.cancelToken,
        data: req["data"],
        options: Options(
          method: req['http_method'],
          responseType: req["bytes"] == true
              ? ResponseType.bytes
              : ResponseType.plain,
          headers: headers,
          extra: extra,
        ),
      );
    } catch (e) {
      error = e.toString();
      if (e is RequestCancelled ||
          (e is DioException && CancelToken.isCancel(e))) {
        scope.recordCancellationAlias(error);
      }
    } finally {
      if (temporaryClient != null &&
          _temporaryClients.remove(temporaryClient)) {
        try {
          temporaryClient.close(force: true);
        } catch (error, stack) {
          _shutdownFailures.add((
            resource: 'temporary HTTP client',
            error: error,
            stack: stack,
          ));
          rethrow;
        }
      }
    }

    Map<String, String> headers = {};

    response?.headers.forEach(
      (name, values) => headers[name] = values.join(','),
    );

    dynamic body = response?.data;
    if (body is! Uint8List && body is List<int>) {
      body = Uint8List.fromList(body);
    }

    return {
      "status": response?.statusCode,
      "headers": headers,
      "body": body,
      "error": error,
    };
  }
}
