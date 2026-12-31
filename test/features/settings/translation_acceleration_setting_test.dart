import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/settings/translation_acceleration_setting.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/image_translation/translation_acceleration.dart';

void main() {
  setUp(() {
    appdata.settings['language'] = 'en-US';
    TranslationAcceleration.lastRun.value = null;
  });

  tearDown(() {
    TranslationAcceleration.lastRun.value = null;
  });

  testWidgets('renders current selection and live last-run status', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationAccelerationSetting(
            selected: TranslationBackend.auto,
            onChanged: (_) async {},
            available: () async => const [TranslationBackend.directML],
          ),
        ),
      ),
    );

    expect(find.text('Local OCR acceleration'), findsOneWidget);
    expect(
      find.text('This device · Automatic\nNo recent OCR run'),
      findsOneWidget,
    );

    TranslationAcceleration.lastRun.value = const TranslationAccelerationReport(
      used: {TranslationBackend.directML, TranslationBackend.cpu},
      fellBack: true,
    );
    await tester.pump();

    expect(
      find.text(
        'This device · Automatic\nLast OCR run used DirectML + CPU · CPU fallback used',
      ),
      findsOneWidget,
    );
  });

  testWidgets('dialog lists probed backends and invokes onChanged on tap', (
    tester,
  ) async {
    TranslationBackend? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationAccelerationSetting(
            selected: TranslationBackend.auto,
            onChanged: (value) async => picked = value,
            available: () async => const [TranslationBackend.directML],
          ),
        ),
      ),
    );

    await tester.tap(find.text('Local OCR acceleration'));
    await tester.pumpAndSettle();

    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text('CPU only'), findsOneWidget);
    expect(find.text('DirectML'), findsOneWidget);

    await tester.tap(find.text('DirectML'));
    await tester.pumpAndSettle();
    expect(picked, TranslationBackend.directML);
  });

  testWidgets('dialog shows notice when saved backend is unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationAccelerationSetting(
            selected: TranslationBackend.coreML,
            onChanged: (_) async {},
            available: () async => const [],
          ),
        ),
      ),
    );

    await tester.tap(find.text('Local OCR acceleration'));
    await tester.pumpAndSettle();

    expect(
      find.text('Core ML is unavailable. OCR will use the CPU.'),
      findsOneWidget,
    );
  });
}
