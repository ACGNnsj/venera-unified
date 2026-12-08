import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

void main() {
  test(
    'the android entry activity keeps a single task with its own affinity',
    () {
      final document = XmlDocument.parse(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      );
      final activity = document
          .findAllElements('activity')
          .singleWhere(
            (element) => _attribute(element, 'name') == '.MainActivity',
          );
      expect(_attribute(activity, 'launchMode'), 'singleTask');
      expect(_attribute(activity, 'taskAffinity'), '');
      expect(_attribute(activity, 'exported'), 'true');
    },
  );

  test('flutter deeplinking stays disabled for the app_links plugin', () {
    final document = XmlDocument.parse(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
    );
    final metaData = document
        .findAllElements('meta-data')
        .singleWhere(
          (element) =>
              _attribute(element, 'name') == 'flutter_deeplinking_enabled',
        );
    expect(_attribute(metaData, 'value'), 'false');
  });

  test('a reused single task activity reports the new intent', () {
    final source = File(
      'android/app/src/main/kotlin/io/github/venera/unified/MainActivity.kt',
    ).readAsStringSync();
    final start = source.indexOf('override fun onNewIntent(intent: Intent)');
    expect(start, greaterThan(-1));
    final body = source.substring(start, start + 400);
    expect(body, contains('setIntent(intent)'));
    expect(
      body.indexOf('setIntent(intent)'),
      lessThan(body.indexOf('super.onNewIntent(intent)')),
    );
  });
}

String? _attribute(XmlElement element, String name) {
  for (final attribute in element.attributes) {
    if (attribute.name.local == name) return attribute.value;
  }
  return null;
}
