import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/app_data_sync_fields.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/image_translation/translation_acceleration.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late String previousDataPath;
  late Map<String, dynamic> previousSettings;

  setUp(() {
    previousDataPath = App.dataPath;
    tempDir = Directory.systemTemp.createTempSync('translation-accel-');
    App.dataPath = tempDir.path;
    previousSettings = Map<String, dynamic>.from(
      jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map,
    );
    TranslationAcceleration.lastRun.value = null;
  });

  tearDown(() {
    previousSettings.forEach((key, value) => appdata.settings[key] = value);
    App.dataPath = previousDataPath;
    TranslationAcceleration.lastRun.value = null;
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('TranslationBackend maps ORT provider names and settings safely', () {
    expect(TranslationBackend.fromSetting(null), TranslationBackend.auto);
    expect(TranslationBackend.fromSetting('unknown'), TranslationBackend.auto);
    expect(TranslationBackend.fromSetting('cpu'), TranslationBackend.cpu);
    expect(
      TranslationBackend.fromSetting('directML'),
      TranslationBackend.directML,
    );
    expect(TranslationBackend.fromSetting('coreML'), TranslationBackend.coreML);
    expect(
      TranslationBackend.fromSetting('xnnpack'),
      TranslationBackend.xnnpack,
    );

    expect(TranslationBackend.directML.ortProviderName, 'DML');
    expect(TranslationBackend.coreML.ortProviderName, 'CoreML');
    expect(TranslationBackend.xnnpack.ortProviderName, 'XNNPACK');
    expect(TranslationBackend.auto.ortProviderName, isNull);
    expect(TranslationBackend.cpu.ortProviderName, isNull);

    expect(
      TranslationBackend.fromOrtProvider('DML'),
      TranslationBackend.directML,
    );
    expect(
      TranslationBackend.fromOrtProvider('CoreML'),
      TranslationBackend.coreML,
    );
    expect(
      TranslationBackend.fromOrtProvider('XNNPACK'),
      TranslationBackend.xnnpack,
    );
    expect(TranslationBackend.fromOrtProvider('CPU'), TranslationBackend.cpu);
    expect(TranslationBackend.fromOrtProvider(null), TranslationBackend.cpu);
    expect(TranslationBackend.fromOrtProvider('UnknownEP'), isNull);
  });

  test(
    'recordRun updates lastRun report and select persists locally',
    () async {
      TranslationAcceleration.recordRun(
        usedProviders: ['DML', 'CPU'],
        fellBack: true,
      );
      final report = TranslationAcceleration.lastRun.value;
      expect(report, isNotNull);
      expect(
        report!.used,
        equals({TranslationBackend.directML, TranslationBackend.cpu}),
      );
      expect(report.fellBack, isTrue);

      await TranslationAcceleration.select(TranslationBackend.cpu);
      expect(TranslationAcceleration.selected, TranslationBackend.cpu);
      expect(appdata.settings[TranslationAcceleration.settingKey], 'cpu');
      expect(TranslationAcceleration.lastRun.value, isNull);
      expect(
        appDataDeviceOnlyFields,
        contains(TranslationAcceleration.settingKey),
      );
    },
  );
}
