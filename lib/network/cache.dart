import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'json_response.dart';
import 'request_scope.dart';

class NetworkCache {
  final Uri uri;

  final Map<String, dynamic> requestHeaders;

  final Map<String, List<String>> responseHeaders;

  final Object? data;

  final DateTime time;

  final int size;

  final ResponseType? responseType;

  const NetworkCache({
    required this.uri,
    required this.requestHeaders,
    required this.responseHeaders,
    required this.data,
    required this.time,
    required this.size,
    this.responseType,
  });
}

class NetworkCacheManager {
  NetworkCacheManager._();

  static final NetworkCacheManager instance = NetworkCacheManager._();

  factory NetworkCacheManager() => instance;

  final Map<Uri, NetworkCache> _cache = {};

  int size = 0;

  NetworkCache? getCache(Uri uri) {
    return _cache[uri];
  }

  static const _maxCacheSize = 10 * 1024 * 1024;

  void setCache(NetworkCache cache) {
    if (_cache.containsKey(cache.uri)) {
      size -= _cache[cache.uri]!.size;
      _cache.remove(cache.uri);
    }
    if (cache.size > _maxCacheSize) {
      return;
    }
    while (_cache.isNotEmpty && size + cache.size > _maxCacheSize) {
      size -= _cache.values.first.size;
      _cache.remove(_cache.keys.first);
    }
    _cache[cache.uri] = cache;
    size += cache.size;
  }

  void removeCache(Uri uri) {
    var cache = _cache[uri];
    if (cache != null) {
      size -= cache.size;
    }
    _cache.remove(uri);
  }

  void clear() {
    _cache.clear();
    size = 0;
  }
}

/// Cache data is shared; validation belongs to the client handling this request.
class NetworkCacheInterceptor extends Interceptor {
  NetworkCacheInterceptor(this._client) : _cache = NetworkCacheManager();

  static const _noCacheExtra = '_veneraNoCache';

  static Object? _removeCacheTimeHeader(Map<String, dynamic> headers) {
    Object? value;
    final toRemove = <String>[];
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'cache-time') {
        final isNo = entry.value?.toString().toLowerCase() == 'no';
        final keepNo = value?.toString().toLowerCase() == 'no';
        if (!keepNo || isNo) {
          value = entry.value;
        }
        toRemove.add(entry.key);
      }
    }
    for (final key in toRemove) {
      headers.remove(key);
    }
    return value;
  }

  final Dio _client;
  final NetworkCacheManager _cache;
  final _originalHeaders = Expando<Map<String, dynamic>>();

  /// Capture headers before cookie/authentication interceptors mutate them.
  /// Replaying a HEAD through the same pipeline must not append cookies twice.
  late final Interceptor captureRequests = InterceptorsWrapper(
    onRequest: (options, handler) {
      _originalHeaders[options] = Map.from(options.headers);
      handler.next(options);
    },
  );

  void _removeIfCurrent(NetworkCache cache) {
    if (identical(_cache.getCache(cache.uri), cache)) {
      _cache.removeCache(cache.uri);
    }
  }

  void _resolve(
    RequestOptions options,
    NetworkCache cache,
    RequestInterceptorHandler handler,
  ) => handler.resolve(
    Response(
      requestOptions: options,
      data: cache.data,
      headers: Headers.fromMap(cache.responseHeaders)
        ..set('venera-cache', 'true'),
      statusCode: 200,
    ),
  );

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.method != 'GET') {
      return handler.next(options);
    }
    var cacheTime = _removeCacheTimeHeader(options.headers);
    if (RequestScope.current?.bypassCache == true) cacheTime = 'no';
    final normalizedCacheTime = cacheTime is String
        ? cacheTime.toLowerCase()
        : null;
    final noCache = normalizedCacheTime == 'no';
    if (noCache) {
      options.extra[_noCacheExtra] = true;
    }
    // URL/header caching cannot represent a GET payload, including a stream
    // that a speculative HEAD must never consume.
    if (options.data != null) return handler.next(options);
    final cache = _cache.getCache(options.uri);
    if (cache == null ||
        !compareHeaders(options.headers, cache.requestHeaders) ||
        (cache.responseType != null &&
            cache.responseType != options.responseType)) {
      return handler.next(options);
    }
    if (noCache) {
      _removeIfCurrent(cache);
      return handler.next(options);
    }
    final cancellation = options.cancelToken?.cancelError;
    if (cancellation != null) return handler.reject(cancellation);
    final age = DateTime.now().difference(cache.time);
    if ((normalizedCacheTime == 'long' && age < const Duration(hours: 6)) ||
        age < const Duration(seconds: 5)) {
      return _resolve(options, cache, handler);
    }
    if (age < const Duration(hours: 2)) {
      try {
        final head =
            options.copyWith(
                method: 'HEAD',
                headers: Map.from(_originalHeaders[options] ?? options.headers),
                // A validation response must be consumed even for a streaming GET.
                responseType: ResponseType.bytes,
              )
              ..data = null
              ..onReceiveProgress = null
              ..onSendProgress = null;
        _removeCacheTimeHeader(head.headers);
        final response = await _client.fetch<dynamic>(head);
        final cancellation = options.cancelToken?.cancelError;
        if (cancellation != null) return handler.reject(cancellation);
        if (response.statusCode == 200 &&
            identical(_cache.getCache(cache.uri), cache) &&
            compareHeaders(options.headers, response.requestOptions.headers) &&
            compareHeaders(cache.responseHeaders, response.headers.map)) {
          return _resolve(options, cache, handler);
        }
      } catch (error, stack) {
        _removeIfCurrent(cache);
        final cancellation = options.cancelToken?.cancelError;
        if (cancellation != null) return handler.reject(cancellation);
        // A server can support GET without implementing HEAD.
        final status = error is DioException
            ? error.response?.statusCode
            : null;
        if (status != 405 && status != 501) {
          return handler.reject(
            error is DioException
                ? error.copyWith(requestOptions: options)
                : DioException(
                    requestOptions: options,
                    error: error,
                    stackTrace: stack,
                  ),
            true,
          );
        }
      }
    }
    _removeIfCurrent(cache);
    handler.next(options);
  }

  static const _ignoredHeaders = <String>{
    'cache-time',
    'prevent-parallel',
    'date',
    'x-varnish',
    'cf-ray',
    'connection',
    'vary',
    'content-encoding',
    'report-to',
    'server-timing',
    'set-cookie',
    'cf-cache-status',
    'cf-request-id',
  };

  static bool _headerValuesEqual(Object? a, Object? b) {
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (a[i] != b[i]) return false;
      }
      return true;
    }
    return a == b;
  }

  static Map<String, dynamic>? _normalizeHeaders(Map<String, dynamic> raw) {
    final normalized = <String, dynamic>{};
    for (final entry in raw.entries) {
      final key = entry.key.toLowerCase();
      if (_ignoredHeaders.contains(key)) continue;
      if (normalized.containsKey(key) &&
          !_headerValuesEqual(normalized[key], entry.value)) {
        return null;
      }
      normalized[key] = entry.value;
    }
    return normalized;
  }

  static bool compareHeaders(Map<String, dynamic> a, Map<String, dynamic> b) {
    final left = _normalizeHeaders(a);
    final right = _normalizeHeaders(b);
    if (left == null || right == null || left.length != right.length) {
      return false;
    }
    for (final entry in left.entries) {
      if (!right.containsKey(entry.key) ||
          !_headerValuesEqual(entry.value, right[entry.key])) {
        return false;
      }
    }
    return true;
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    if (response.requestOptions.method != "GET" ||
        response.requestOptions.data != null ||
        response.requestOptions.extra[_noCacheExtra] == true) {
      return handler.next(response);
    }
    if (response.statusCode != null && response.statusCode! >= 400) {
      return handler.next(response);
    }
    if (isMalformedExpectedJsonResponse(response)) {
      _cache.removeCache(response.requestOptions.uri);
      return handler.next(response);
    }
    var size = _calculateSize(response.data);
    if (size != null && size < 1024 * 1024 && size > 0) {
      var cache = NetworkCache(
        uri: response.requestOptions.uri,
        requestHeaders: response.requestOptions.headers,
        responseHeaders: Map.from(response.headers.map),
        data: response.data,
        time: DateTime.now(),
        size: size,
        responseType: response.requestOptions.responseType,
      );
      _cache.setCache(cache);
    }
    handler.next(response);
  }

  static int? _calculateSize(Object? data) {
    if (data == null) {
      return 0;
    }
    if (data is List<int>) {
      return data.length;
    }
    if (data is Uint8List) {
      return data.length;
    }
    if (data is String) {
      if (data.trim().isEmpty) {
        return 0;
      }
      if (data.length < 512 && data.contains("IP address")) {
        return 0;
      }
      return data.length * 4;
    }
    if (data is Map) {
      return data.toString().length * 4;
    }
    return null;
  }
}
