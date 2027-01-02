import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/network/cache.dart';

void main() {
  NetworkCache cache(Uri uri, int size, {Map<String, dynamic>? headers}) {
    return NetworkCache(
      uri: uri,
      requestHeaders: headers ?? const {},
      responseHeaders: const {},
      data: 'cached-body',
      time: DateTime.now(),
      size: size,
    );
  }

  test('setCache evicts older entries before exceeding memory limit', () {
    final manager = NetworkCacheManager()..clear();
    final first = Uri.parse('https://example.com/first');
    final second = Uri.parse('https://example.com/second');

    manager.setCache(cache(first, 6 * 1024 * 1024));
    manager.setCache(cache(second, 6 * 1024 * 1024));

    expect(manager.getCache(first), isNull);
    expect(manager.getCache(second), isNotNull);
    expect(manager.size, lessThanOrEqualTo(10 * 1024 * 1024));
  });

  test('setCache replacement keeps size accounting correct', () {
    final manager = NetworkCacheManager()..clear();
    final uri = Uri.parse('https://example.com/image');

    manager.setCache(cache(uri, 1024));
    manager.setCache(cache(uri, 2048));

    expect(manager.getCache(uri), isNotNull);
    expect(manager.size, 2048);
  });

  test('setCache skips entries larger than memory limit', () {
    final manager = NetworkCacheManager()..clear();
    final uri = Uri.parse('https://example.com/large-image');

    manager.setCache(cache(uri, 11 * 1024 * 1024));

    expect(manager.getCache(uri), isNull);
    expect(manager.size, 0);
  });

  test('setCache removes old entry when replacement is too large', () {
    final manager = NetworkCacheManager()..clear();
    final uri = Uri.parse('https://example.com/image');

    manager.setCache(cache(uri, 1024));
    manager.setCache(cache(uri, 11 * 1024 * 1024));

    expect(manager.getCache(uri), isNull);
    expect(manager.size, 0);
  });

  test('compareHeaders handles casing, collisions, and null values', () {
    expect(
      NetworkCacheInterceptor.compareHeaders(
        {'Authorization': 'Bearer a', 'Cache-Time': 'long'},
        {'authorization': 'Bearer a'},
      ),
      isTrue,
    );
    expect(
      NetworkCacheInterceptor.compareHeaders(
        {'Authorization': 'Bearer a', 'authorization': 'Bearer b'},
        {'authorization': 'Bearer b'},
      ),
      isFalse,
    );
    expect(
      NetworkCacheInterceptor.compareHeaders({'x-a': null}, {'x-b': null}),
      isFalse,
    );
  });

  test(
    'cache-time no skips storing response and keeps other credentials cached',
    () async {
      final manager = NetworkCacheManager()..clear();
      addTearDown(manager.clear);
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      final interceptor = NetworkCacheInterceptor(dio);
      dio.interceptors.add(interceptor);
      dio.httpClientAdapter = _StaticAdapter('fresh-response');

      final uri = Uri.parse('https://example.com/account-data');
      manager.setCache(
        cache(uri, 64, headers: const {'authorization': 'Bearer other'}),
      );

      final response = await dio.get<String>(
        uri.toString(),
        options: Options(
          headers: {'Cache-Time': 'no', 'authorization': 'Bearer current'},
        ),
      );
      expect(response.data, 'fresh-response');
      expect(
        response.requestOptions.headers.containsKey('Cache-Time'),
        isFalse,
      );
      // Other credential's entry stays intact and no-cache response is not stored.
      expect(
        manager.getCache(uri)?.requestHeaders['authorization'],
        'Bearer other',
      );

      // Same credential with cache-time: no evicts the stale entry and does not cache.
      await dio.get<String>(
        uri.toString(),
        options: Options(
          headers: {'cache-time': 'no', 'authorization': 'Bearer other'},
        ),
      );
      expect(manager.getCache(uri), isNull);

      // Direct case-sensitive header maps with colliding cache-time keys keep
      // 'no' sticky (fail closed) and prevent caching the response.
      final collidingOptions = _CaseSensitiveRequestOptions(
        path: uri.toString(),
        method: 'GET',
        rawHeaders: <String, dynamic>{
          'Cache-Time': 'no',
          'cache-time': 'long',
          'authorization': 'Bearer other',
        },
      );
      await interceptor.onRequest(
        collidingOptions,
        RequestInterceptorHandler(),
      );
      expect(collidingOptions.headers.containsKey('Cache-Time'), isFalse);
      expect(collidingOptions.headers.containsKey('cache-time'), isFalse);
      interceptor.onResponse(
        Response<String>(
          requestOptions: collidingOptions,
          data: 'fresh-response',
          statusCode: 200,
        ),
        ResponseInterceptorHandler(),
      );
      expect(manager.getCache(uri), isNull);
    },
  );
}

class _StaticAdapter implements HttpClientAdapter {
  _StaticAdapter(this.body);

  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(body, 200);
  }

  @override
  void close({bool force = false}) {}
}

class _CaseSensitiveRequestOptions extends RequestOptions {
  _CaseSensitiveRequestOptions({
    required super.path,
    required super.method,
    required Map<String, dynamic> rawHeaders,
  }) : _rawHeaders = rawHeaders;

  final Map<String, dynamic> _rawHeaders;

  @override
  Map<String, dynamic> get headers => _rawHeaders;
}
