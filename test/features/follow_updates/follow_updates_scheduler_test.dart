import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'every desktop scheduler definition runs the headless subscribe command',
    () {
      const definitions = <String, String>{
        'windows': 'tool/follow_updates_scheduler/windows_task_scheduler.xml',
        'macos': 'tool/follow_updates_scheduler/macos_launchd.plist',
        'linux': 'tool/follow_updates_scheduler/linux_systemd_user.service',
      };
      definitions.forEach((name, path) {
        final file = File(path);
        expect(
          file.existsSync(),
          isTrue,
          reason: 'missing $name definition: $path',
        );
        expect(
          file.readAsStringSync(),
          contains('--headless updatesubscribe'),
          reason: '$name definition must call --headless updatesubscribe',
        );
      });

      final timer = File(
        'tool/follow_updates_scheduler/linux_systemd_user.timer',
      );
      expect(timer.existsSync(), isTrue);
      expect(timer.readAsStringSync(), contains('linux_systemd_user.service'));
    },
  );
}
