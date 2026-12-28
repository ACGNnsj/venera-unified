import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/features/settings/settings.dart';
import 'package:venera_unified/foundation/appdata.dart';

void main() {
  testWidgets(
    'evaluator awaits promises, formats results and exposes async errors',
    (tester) async {
      final oldLanguage = appdata.settings['language'];
      appdata.settings['language'] = 'en-US';
      addTearDown(() => appdata.settings['language'] = oldLanguage);
      var response = Completer<Object?>();
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DebugPage(
              evaluate: (_) {
                calls++;
                return response.future;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('Run'));
      await tester.pump();
      expect(find.text('Run'), findsNothing);
      expect(calls, 1);
      response.complete({'chapters': 3});
      await tester.pump();
      expect(find.text('{\n  "chapters": 3\n}'), findsOneWidget);
      response = Completer<Object?>();
      await tester.tap(find.text('Run'));
      response.completeError('source parse failed');
      await tester.pump();
      expect(find.text('source parse failed'), findsOneWidget);
      expect(find.text('Run'), findsOneWidget);
    },
  );

  testWidgets('late evaluator results after leaving the page are safe', (
    tester,
  ) async {
    final response = Completer<Object?>();
    final key = GlobalKey<DebugPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DebugPage(key: key, evaluate: (_) => response.future),
        ),
      ),
    );
    final running = key.currentState!.run();
    await tester.pumpWidget(const SizedBox());
    response.complete('late');
    await running;
    expect(tester.takeException(), isNull);
  });

  testWidgets('DebugPage shows disk cache breakdown', (tester) async {
    final oldLanguage = appdata.settings['language'];
    appdata.settings['language'] = 'en-US';
    addTearDown(() => appdata.settings['language'] = oldLanguage);

    final dir = Directory.systemTemp.createTempSync('debug-cache-');
    addTearDown(() => dir.deleteSync(recursive: true));

    void writeSample(String relativePath, int length, int fill) {
      final file = File('${dir.path}/$relativePath');
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(List.filled(length, fill));
    }

    writeSample('cache/0/img1', 100, 1);
    writeSample('cache/0/img2', 200, 2);
    writeSample('archive-download-abc/download.zip', 300, 3);
    writeSample('oat_primary/arm64/base.art', 400, 4);
    writeSample('image_favorites/fav1', 150, 5);

    String? copiedText;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = SystemChannels.platform;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'Clipboard.setData') {
        copiedText = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    final page = DebugPage(cachePath: dir.path);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
    await tester.pump();

    final measureBtn = find.text('Measure disk');
    final list = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(measureBtn, 300, scrollable: list);
    await tester.ensureVisible(measureBtn);
    await tester.pump();
    await tester.tap(measureBtn);
    await tester.pump();

    for (var i = 0; i < 40; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      });
      await tester.pump();
      if (find.text('Tap Measure disk below').evaluate().isEmpty) {
        break;
      }
    }

    expect(find.text('Disk cache'), findsOneWidget);
    expect(find.text('Browsing disk cache'), findsOneWidget);
    expect(find.text('Download staging'), findsOneWidget);
    expect(find.text('Other / system files'), findsOneWidget);
    expect(find.text('Cache folder total'), findsOneWidget);

    final values = tester
        .widgetList<SelectableText>(find.byType(SelectableText))
        .map((w) => w.data ?? '')
        .toList();
    const runtimeLabel = 'Android runtime cache (safe to ignore)';
    expect(values, contains(contains('2 files / 300 B')));
    expect(values, contains(contains('1 files / 300 B')));
    expect(values, contains(contains('oat_primary')));
    expect(values, contains(contains(runtimeLabel)));
    expect(values, contains(contains('Image favorites cache')));
    expect(values, contains(contains('5 files / 1.12 KB')));

    final copyBtn = find.text('Copy snapshot');
    await tester.ensureVisible(copyBtn);
    await tester.pump();
    await tester.tap(copyBtn);
    await tester.pump();
    const browsingLine = 'Browsing Disk Cache (cache/): 2 files, 300 B';
    expect(copiedText, isNotNull);
    expect(copiedText, contains(browsingLine));
    expect(copiedText, contains('Download Staging: 1 files, 300 B'));
    expect(copiedText, contains('oat_primary: 1 files, 400 B'));
    expect(copiedText, contains('Cache Folder Total: 5 files, 1.12 KB'));
  });

  testWidgets('late disk measurement is safe after unmount', (tester) async {
    final pending = Completer<CacheDiskBreakdown>();
    final key = GlobalKey<DebugPageState>();
    final page = DebugPage(
      key: key,
      cachePath: '/tmp/unused',
      measureDisk: (_) => pending.future,
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
    final measuring = key.currentState!.refreshDiskSizes();
    await tester.pumpWidget(const SizedBox());
    const empty = CacheDiskBreakdown(
      staging: (0, 0),
      imageDiskCache: (0, 0),
      other: (0, 0),
      otherEntries: {},
    );
    pending.complete(empty);
    await measuring;
    expect(tester.takeException(), isNull);
  });
}
