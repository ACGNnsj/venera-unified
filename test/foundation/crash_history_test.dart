import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/diagnostic_redactor.dart';
import 'package:venera_unified/foundation/native_diagnostics.dart';
import 'package:venera_unified/foundation/run_snapshots.dart';
import 'package:venera_unified/foundation/session_guard.dart';

void main() {
  tearDown(SessionGuard.resetForTesting);

  test('DiagnosticRedactor hides secrets, escaped fields, URLs, paths', () {
    final redactor = DiagnosticRedactor(
      names: const ['MySecretSource'],
      secrets: const ['supersecret123'],
    );
    const input =
        'Authorization: Bearer abcdefgh123456\n'
        r'{"payload":"{\"token\":\"tok_987654\",\"title\":\"Private Comic\"}"}'
        '\nhttps://user:pass@comics.example.org/secret/ch1.jpg?token=xyz\n'
        'email alice@example.com at /Users/alice/docs and MySecretSource supersecret123';

    final out = redactor.redact(input);
    expect(out, isNot(contains('abcdefgh123456')));
    expect(out, isNot(contains('tok_987654')));
    expect(out, isNot(contains('Private Comic')));
    expect(out, isNot(contains('comics.example.org')));
    expect(out, isNot(contains('alice@example.com')));
    expect(out, isNot(contains('/Users/alice')));
    expect(out, isNot(contains('MySecretSource')));
    expect(out, isNot(contains('supersecret123')));
    expect(out, contains('<hidden>'));
    expect(out, contains('site-1'));
    expect(out, contains('/Users/<user>'));
    expect(out, contains('<email>'));
  });

  test('RunSnapshots bounds sample count and isolates by session id', () async {
    final dir = Directory.systemTemp.createTempSync('run-snapshots-');
    addTearDown(() => dir.deleteSync(recursive: true));

    var tick = 1000;
    final snapshots = RunSnapshots(
      dir,
      42,
      now: () => DateTime.fromMillisecondsSinceEpoch(tick += 1000),
    );
    snapshots.readers.add(
      () => (mode: 'galleryLeftToRight', page: 7, width: 1080, height: 1920),
    );
    await snapshots.capture();
    snapshots.dispose();

    // Wrong session id must not consume another session's samples.
    expect(RunSnapshots.take(dir, 99), isEmpty);

    // Re-capture and consume with matching id.
    final snapshots2 = RunSnapshots(
      dir,
      42,
      now: () => DateTime.fromMillisecondsSinceEpoch(tick += 1000),
    );
    snapshots2.readers.add(
      () => (mode: 'galleryLeftToRight', page: 9, width: 1080, height: 1920),
    );
    await snapshots2.capture();
    snapshots2.dispose();

    final taken = RunSnapshots.take(dir, 42);
    expect(taken, hasLength(1));
    expect(taken.single.values['page'], 9);
    expect(taken.single.values['mode'], 'galleryLeftToRight');
  });

  test('SessionGuard archives abnormal exits and isolates records', () async {
    final dir = Directory.systemTemp.createTempSync('session-guard-');
    addTearDown(() => dir.deleteSync(recursive: true));

    var clockMs = 1700000000000;
    DateTime nextClock() =>
        DateTime.fromMillisecondsSinceEpoch(clockMs += 10000);

    // Launch 1: crashes without clean exit, with an unhandled error containing a secret.
    await SessionGuard.start(
      dataPath: dir.path,
      version: '1.22.5',
      platform: 'android',
      clock: nextClock,
      nativeExitLoader: ({bool withTrace = false, int? expectedAt}) async =>
          null,
    );
    SessionGuard.recordUnhandledError(
      StateError('Failed fetching https://secret.example.com/a?token=abc123'),
      StackTrace.current,
    );

    // Launch 2: correlates Android CRASH_NATIVE exit and archives Launch 1.
    final nativeExitAt = clockMs + 5000;
    await SessionGuard.start(
      dataPath: dir.path,
      version: '1.22.5',
      platform: 'android',
      clock: nextClock,
      nativeExitLoader: ({bool withTrace = false, int? expectedAt}) async =>
          ProcessExitEvidence(
            kind: 'crash',
            name: 'CRASH_NATIVE',
            reason: 5,
            description: 'SIGSEGV token=native_secret',
            at: nativeExitAt,
            status: 11,
            pssKb: 120000,
            rssKb: 180000,
            tracePreview: 'backtrace /home/bob/app.so',
          ),
    );

    final afterCrash = SessionGuard.reports();
    expect(afterCrash, hasLength(1));
    expect(afterCrash.single.finding, ExitFinding.nativeCrash);
    expect(afterCrash.single.exitEvidence?.at, nativeExitAt);
    expect(
      afterCrash.single.exitEvidence?.description,
      isNot(contains('native_secret')),
    );
    expect(afterCrash.single.lastError, isNot(contains('secret.example.com')));

    final formatted = SessionGuard.formatReport(afterCrash.single);
    expect(formatted, contains('Native crash'));
    expect(formatted, contains('CRASH_NATIVE'));
    expect(formatted, isNot(contains('native_secret')));
    expect(formatted, isNot(contains('/home/bob')));

    // Launch 3: same stale nativeExitAt must NOT be re-attached to Launch 2.
    await SessionGuard.start(
      dataPath: dir.path,
      version: '1.22.5',
      platform: 'android',
      clock: nextClock,
      nativeExitLoader: ({bool withTrace = false, int? expectedAt}) async =>
          ProcessExitEvidence(
            kind: 'crash',
            name: 'CRASH_NATIVE',
            reason: 5,
            description: 'stale exit',
            at: nativeExitAt,
            status: 11,
          ),
    );

    final afterSecond = SessionGuard.reports();
    expect(afterSecond, hasLength(2));
    expect(afterSecond.first.finding, ExitFinding.uncleanExit);
    expect(afterSecond.first.exitEvidence, isNull);

    // Clean exit on Launch 3 should not archive a new report on Launch 4.
    SessionGuard.markCleanExit();
    await SessionGuard.start(
      dataPath: dir.path,
      version: '1.22.5',
      platform: 'android',
      clock: nextClock,
      nativeExitLoader: ({bool withTrace = false, int? expectedAt}) async =>
          null,
    );
    expect(SessionGuard.reports(), hasLength(2));

    // Delete single & clear all.
    await SessionGuard.deleteReport(afterSecond.first.id);
    expect(SessionGuard.reports(), hasLength(1));
    await SessionGuard.clearReports();
    expect(SessionGuard.reports(), isEmpty);
  });
}
