import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rhttp/rhttp.dart' as rhttp;
import 'package:venera_unified/network/rhttp_stream_request.dart';

void main() {
  test('active transfer exceeding inactivityTimeout still completes', () async {
    final body = StreamController<Uint8List>();
    final finished = Completer<void>();
    var cancels = 0;
    final request = RHttpStreamRequest(
      options: RequestOptions(path: 'https://example.test/dav/backup.zip'),
      settings: Future.value(const rhttp.ClientSettings()),
      upload: null,
      statusMessage: (_) => 'OK',
      inactivityTimeout: const Duration(milliseconds: 50),
      start: (options, settings, upload) async => RHttpStreamCall(
        response: Future.value((
          statusCode: 200,
          headers: <String, List<String>>{},
        )),
        body: body.stream,
        finished: finished.future,
        cancel: () async {
          cancels++;
          if (!finished.isCompleted) finished.complete();
        },
      ),
    );

    final response = await request.response;
    final collected = response.stream.expand((chunk) => chunk).toList();
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
      body.add(Uint8List.fromList([i]));
    }
    await body.close();
    finished.complete();
    expect(await collected, [0, 1, 2, 3]);
    expect(cancels, 0);
    await request.done;
  });

  test(
    'stalled headers trigger receiveTimeout and cancel native call',
    () async {
      final headers =
          Completer<({int statusCode, Map<String, List<String>> headers})>();
      final body = StreamController<Uint8List>();
      final finished = Completer<void>();
      var cancels = 0;
      final request = RHttpStreamRequest(
        options: RequestOptions(path: 'https://example.test/dav/backup.zip'),
        settings: Future.value(const rhttp.ClientSettings()),
        upload: null,
        statusMessage: (_) => 'OK',
        inactivityTimeout: const Duration(milliseconds: 30),
        start: (options, settings, upload) async => RHttpStreamCall(
          response: headers.future,
          body: body.stream,
          finished: finished.future,
          cancel: () async {
            cancels++;
            if (!headers.isCompleted) {
              headers.completeError(StateError('aborted'));
            }
            if (!body.isClosed) unawaited(body.close());
            if (!finished.isCompleted) finished.complete();
          },
        ),
      );

      await expectLater(
        request.response,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.receiveTimeout,
          ),
        ),
      );
      await request.done;
      expect(cancels, 1);
    },
  );

  test(
    'stalled body triggers receiveTimeout and cancels native call',
    () async {
      final body = StreamController<Uint8List>();
      final finished = Completer<void>();
      var cancels = 0;
      final request = RHttpStreamRequest(
        options: RequestOptions(path: 'https://example.test/dav/backup.zip'),
        settings: Future.value(const rhttp.ClientSettings()),
        upload: null,
        statusMessage: (_) => 'OK',
        inactivityTimeout: const Duration(milliseconds: 30),
        start: (options, settings, upload) async => RHttpStreamCall(
          response: Future.value((
            statusCode: 200,
            headers: <String, List<String>>{},
          )),
          body: body.stream,
          finished: finished.future,
          cancel: () async {
            cancels++;
            if (!body.isClosed) unawaited(body.close());
            if (!finished.isCompleted) finished.complete();
          },
        ),
      );

      final response = await request.response;
      body.add(Uint8List.fromList([1]));
      await expectLater(
        response.stream.toList(),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.receiveTimeout,
          ),
        ),
      );
      await request.done;
      expect(cancels, 1);
    },
  );
}
