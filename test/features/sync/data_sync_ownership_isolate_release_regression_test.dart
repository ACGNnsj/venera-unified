import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera_unified/features/sync/data_sync_ownership.dart';

import '../../support/dart_vm.dart';

void main() {
  late Directory root;
  setUp(
    () => root = Directory.systemTemp.createTempSync('sync-ownership-isolate-'),
  );
  tearDown(() => root.deleteSync(recursive: true));

  for (final application in [false, true]) {
    test('a terminated isolate releases ownership without deleting data '
        '(application=$application)', () async {
      final history = File('${root.path}/history.db');
      history.writeAsStringSync('data');
      final before = history.readAsBytesSync();

      final process = await startProbeProcess([
        '--packages=${p.absolute('.dart_tool/package_config.json')}',
        'test/fixtures/data_sync_ownership_isolate_probe.dart',
        root.path,
        if (application) 'application',
      ]);
      final stdout = await process.stdout.transform(utf8.decoder).join();
      final stderr = await process.stderr.transform(utf8.decoder).join();
      expect(await process.exitCode, 0, reason: stderr);
      expect(stdout.trim(), 'reacquired');
      expect(stderr.trim(), isEmpty);
      expect(history.readAsBytesSync(), before);
      final lock = File(
        '${root.path}/'
        '${application ? SqliteDataSyncOwnership.applicationDataFileName : SqliteDataSyncOwnership.fileName}',
      );
      expect(lock.existsSync(), isTrue);
    });
  }
}
