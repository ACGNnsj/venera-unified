import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/settings/image_translation.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/image_translation/llm_translator.dart';

void _prepare() {
  final root = Directory.systemTemp.createTempSync('image-translation-');
  App.dataPath = root.path;
  final previous = jsonDecode(jsonEncode(appdata.toJson()['settings'])) as Map;
  addTearDown(() {
    previous.forEach((key, value) => appdata.settings[key] = value);
    root.deleteSync(recursive: true);
  });
}

/// Puts the provider list back into its fresh-install state.
void _resetProviderSettings() {
  final settings = appdata.toJson()['settings'] as Map;
  settings.remove('imageTranslationProviders');
  settings.remove('imageTranslationActiveProviderId');
  settings.remove('imageTranslationScripts');
}

Future<void> _pumpPage(WidgetTester tester) async {
  _prepare();
  await tester.pumpWidget(
    const MaterialApp(home: Scaffold(body: ImageTranslationSettings())),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('image translation settings renders all four sections', (
    tester,
  ) async {
    await _pumpPage(tester);

    expect(find.text('Image Translation'), findsWidgets);
    expect(find.text('Language & text removal'), findsOneWidget);
    expect(find.text('Translation providers'), findsOneWidget);
    expect(find.text('Glossary', skipOffstage: false), findsOneWidget);
    expect(find.text('Custom languages', skipOffstage: false), findsOneWidget);
    expect(
      find.text('Translation models', skipOffstage: false),
      findsOneWidget,
    );
    // Untouched install: no providers, no glossaries, model ids listed.
    expect(find.text('No providers yet'), findsOneWidget);
    expect(find.text('No glossaries yet', skipOffstage: false), findsOneWidget);
    expect(find.text('text_detector', skipOffstage: false), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('add provider dialog opens with openai fields', (tester) async {
    await _pumpPage(tester);

    await tester.tap(find.text('Add provider'));
    await tester.pumpAndSettle();

    expect(find.text('API URL'), findsOneWidget);
    expect(find.text('Model'), findsOneWidget);
    expect(find.text('Save'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('saving a new provider persists it and closes the dialog', (
    tester,
  ) async {
    await _pumpPage(tester);
    // A fresh install has no provider list yet, so this covers the first add.
    _resetProviderSettings();
    addTearDown(_resetProviderSettings);

    await tester.tap(find.text('Add provider'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Provider name'),
      'Test provider',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'API URL'),
      'https://example.com/v1',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Model'),
      'test-model',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(
      tester.takeException(),
      isNull,
      reason: 'saving a valid provider must not raise an exception',
    );
    expect(
      find.text('Save'),
      findsNothing,
      reason: 'the provider dialog must close after saving',
    );

    final stored = appdata.settings['imageTranslationProviders'];
    expect(stored, isA<List>());
    expect(stored, hasLength(1));
    final saved = (stored as List).first as Map;
    expect(saved['name'], 'Test provider');
    expect(saved['url'], 'https://example.com/v1');
    expect(saved['model'], 'test-model');

    expect(LlmProviderStore.providers, hasLength(1));
    expect(LlmProviderStore.providers.single.url, 'https://example.com/v1');
    expect(find.text('Test provider'), findsOneWidget);
  });
}
