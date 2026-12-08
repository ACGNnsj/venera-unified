import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/settings/keyword_blocking.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Regression coverage for the unified equivalent of upstream
/// CyrilPeng/Venera-Next 6a5c0c54 ("fix(settings): 同步主线并修整关键词删除弹窗").
///
/// Only the keyword delete-dialog contract is taken from that merge: the
/// confirmation names the rule, cancelling keeps it, confirming removes it
/// durably before the editor is released, and a rule that vanished elsewhere
/// is reported as stale instead of being deleted.
void main() {
  App.dataPath = Directory.systemTemp.path;
  setUpAll(() async {
    await AppTranslation.init();
  });

  const deleteKey = ValueKey('keyword-rule-delete');
  const confirmKey = ValueKey('keyword-rule-delete-confirm');

  Directory prepare() {
    final root = Directory.systemTemp.createTempSync('keyword-rule-delete-');
    App.dataPath = root.path;
    appdata.settings['language'] = 'en-US';
    appdata.settings['disableSyncFields'] = '';
    appdata.settings['blockedWords'] = <String>[];
    appdata.settings['blockedCommentWords'] = <String>[];
    appdata.settings['blockedWordRules'] = <String, String>{};
    appdata.settings['blockedCommentWordRules'] = <String, String>{};
    addTearDown(() {
      App.dataPath = Directory.systemTemp.path;
      if (root.existsSync()) root.deleteSync(recursive: true);
    });
    return root;
  }

  Map<String, dynamic> saved(Directory root) =>
      (jsonDecode(File('${root.path}/appdata.json').readAsStringSync())
              as Map)['settings']
          as Map<String, dynamic>;

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// The durable save runs on the real event loop, so give it real time while
  /// the fake clock keeps the dialog animations moving.
  Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> openEditor(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: KeywordBlockingSettings())),
    );
    await tester.pumpAndSettle();
    await tap(tester, find.widgetWithText(ListTile, 'bl'));
    expect(find.byKey(deleteKey), findsOneWidget);
  }

  testWidgets('the confirmation names the rule and cancelling keeps it', (
    tester,
  ) async {
    prepare();
    appdata.settings['blockedWords'] = ['bl'];
    await openEditor(tester);
    await tap(tester, find.byKey(deleteKey));
    expect(find.text('Delete rule'.tl), findsOneWidget);
    expect(
      find.text('Delete the keyword rule "@a"?'.tlParams({'a': 'bl'})),
      findsOneWidget,
    );
    await tap(tester, find.widgetWithText(TextButton, 'Cancel'.tl));
    expect(find.byKey(confirmKey), findsNothing);
    expect(appdata.settings['blockedWords'], ['bl']);
    expect(find.widgetWithText(ListTile, 'bl'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('confirming removes the rule durably and releases the editor', (
    tester,
  ) async {
    final root = prepare();
    appdata.settings['blockedWords'] = ['bl'];
    await openEditor(tester);
    await tap(tester, find.byKey(deleteKey));
    await tester.ensureVisible(find.byKey(confirmKey));
    await tester.tap(find.byKey(confirmKey));
    await tester.pump();
    // The editor is released only after the durable save finished.
    await pumpUntil(tester, () => find.byKey(deleteKey).evaluate().isEmpty);
    expect(find.byKey(deleteKey), findsNothing);
    expect(appdata.settings['blockedWords'], isEmpty);
    expect(saved(root)['blockedWords'] ?? const <String>[], isEmpty);
    expect(find.widgetWithText(ListTile, 'bl'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a rule removed elsewhere is reported as stale', (tester) async {
    prepare();
    appdata.settings['blockedWords'] = ['bl'];
    await openEditor(tester);
    await tap(tester, find.byKey(deleteKey));
    // The rule disappears from the shared settings while the editor is open.
    await tester.runAsync(() async {
      await appdata.updateSettings(
        (settings) => settings['blockedWords'] = <String>[],
        sync: false,
      );
    });
    await tester.pump();
    await tester.ensureVisible(find.byKey(confirmKey));
    await tester.tap(find.byKey(confirmKey));
    await tester.pump();
    const stale = 'The rule changed. Close and reopen the editor.';
    await pumpUntil(tester, () => find.text(stale.tl).evaluate().isNotEmpty);
    expect(find.text(stale.tl), findsOneWidget);
    expect(find.byKey(confirmKey), findsNothing);
    expect(find.byKey(deleteKey), findsOneWidget);
    expect(tester.widget<TextButton>(find.byKey(deleteKey)).onPressed, isNull);
    expect(appdata.settings['blockedWords'], isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
