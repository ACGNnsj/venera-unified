import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/foundation/error_message.dart';

void main() {
  test('formats HTTP status codes and WebDAV errors with raw detail', () {
    final dio401 = DioException(
      requestOptions: RequestOptions(path: 'https://user:secret@dav.test/'),
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: RequestOptions(path: 'https://user:secret@dav.test/'),
        statusCode: 401,
        statusMessage: 'Unauthorized',
      ),
    );
    final formatted401 = formatUserError(dio401);
    expect(formatted401, contains('HTTP 401'));
    expect(formatted401, contains('Raw error:'));
    expect(formatted401, isNot(contains('secret')));

    final invalidCfg = formatUserError('Invalid WebDAV configuration');
    expect(invalidCfg, contains('Invalid WebDAV configuration.'));
    expect(invalidCfg, contains('Raw error: Invalid WebDAV configuration'));

    final statusString = formatUserError('Invalid Status Code: 429');
    expect(statusString, contains('HTTP 429'));
    expect(statusString, contains('Raw error: Invalid Status Code: 429'));
  });

  test('redacts URL credentials and strips stack frames', () {
    final err = DioException(
      requestOptions: RequestOptions(path: 'https://alice:pw123@example.com/a'),
      type: DioExceptionType.connectionError,
      error:
          'Failed host lookup: https://alice:pw123@example.com/a\n'
          '#0   connect (package:foo/bar.dart:12:3)\n'
          '<asynchronous suspension>',
    );
    final formatted = formatUserError(err);
    expect(formatted, contains('DNS'));
    expect(formatted, contains('https://***@example.com/a'));
    expect(formatted, isNot(contains('alice:pw123')));
    expect(formatted, isNot(contains('#0')));
    expect(formatted, isNot(contains('<asynchronous suspension>')));
  });

  test('formats runtime exceptions and preserves prefixes', () {
    expect(
      formatUserError(TimeoutException('slow')),
      contains('Operation timed out'),
    );
    expect(
      formatUserError(const HandshakeException('cert expired')),
      contains('TLS/SSL'),
    );
    expect(
      formatUserError(const FileSystemException('disk full')),
      contains('local file'),
    );
    expect(
      formatUserError('ArchiveException: bad zip'),
      contains('corrupted or incomplete'),
    );
    expect(
      formatUserError('${remoteNewerBackupPrefix}2026-12-28'),
      '${remoteNewerBackupPrefix}2026-12-28',
    );
    expect(
      formatUserError('CloudflareException: challenge'),
      'CloudflareException: challenge',
    );
    expect(formatUserError('plain message'), 'plain message');
  });

  test('is idempotent on already formatted messages', () {
    final once = formatUserError('Invalid Status Code: 503');
    expect(formatUserError(once), once);
  });

  testWidgets('showDialogMessage renders selectable scrollable text', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showDialogMessage(context, 'Error', 'Summary\n\nRaw error: x'),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byType(SelectableText), findsOneWidget);
    expect(find.text('Summary\n\nRaw error: x'), findsOneWidget);
  });

  test('redacts passwords containing / or @ in URLs', () {
    final slashUrl = formatUserError(
      'SocketException: https://user:pa/ss@dav.example.com/path',
    );
    expect(slashUrl, contains('https://***@dav.example.com/path'));
    expect(slashUrl, isNot(contains('pa/ss')));

    final atUrl = formatUserError(
      'SocketException: https://user:p@ss@dav.example.com/path',
    );
    expect(atUrl, contains('https://***@dav.example.com/path'));
    expect(atUrl, isNot(contains('p@ss')));
  });

  test('formats serialized Dio, FormatException, and FileSystemException', () {
    final dioText = formatUserError(
      'DioException [bad response]: This exception was thrown because '
      'the response has a status code of 403 and RequestOptions.validateStatus',
    );
    expect(dioText, contains('HTTP 403'));
    expect(dioText, contains('Raw error:'));

    final fmtText = formatUserError('FormatException: Unexpected character');
    expect(fmtText, contains('corrupted data format'));

    final fsText = formatUserError('FileSystemException: Cannot open file');
    expect(fsText, contains('local file'));
  });
}
