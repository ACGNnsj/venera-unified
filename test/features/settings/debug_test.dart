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

  testWidgets(
    'DebugPage separates browsing cache, download staging, and other files',
    (tester) async {
      final oldLanguage = appdata.settings['language'];
      appdata.settings['language'] = 'en-US';
      addTearDown(() => appdata.settings['language'] = oldLanguage);

      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('debug-cache-breakdown-'),
      ))!;
      addTearDown(() => tester.runAsync(() => dir.delete(recursive: true)));

      Directory('${dir.path}/cache/0').createSync(recursive: true);
      File('${dir.path}/cache/0/img1').writeAsBytesSync(List.filled(100, 1));
      File('${dir.path}/cache/0/img2').writeAsBytesSync(List.filled(200, 2));
      Directory('${dir.path}/archive-download-abc').createSync(recursive: true);
      File(
        '${dir.path}/archive-download-abc/download.zip',
      ).writeAsBytesSync(List.filled(300, 3));
      Directory('${dir.path}/oat_primary/arm64').createSync(recursive: true);
      File(
        '${dir.path}/oat_primary/arm64/base.art',
      ).writeAsBytesSync(List.filled(400, 4));
      Directory('${dir.path}/image_favorites').createSync(recursive: true);
      File(
        '${dir.path}/image_favorites/fav1',
      ).writeAsBytesSync(List.filled(150, 5));

      String? copiedText;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedText = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: DebugPage(cachePath: dir.path))),
      );
      await tester.pump();

      final measureBtn = find.text('Measure disk');
      await tester.scrollUntilVisible(
        measureBtn,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(measureBtn);
      await tester.pump();
      await tester.tap(measureBtn);
      await tester.pump();

      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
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

      final selectableValues = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((w) => w.data ?? '')
          .toList();
      expect(
        selectableValues,
        contains(contains('2 files / 300 B')),
        reason: 'Actual SelectableText values: $selectableValues',
      );
      expect(selectableValues, contains(contains('1 files / 300 B')));
      expect(selectableValues, contains(contains('oat_primary')));
      expect(
        selectableValues,
        contains(contains('Android runtime cache (safe to ignore)')),
      );
      expect(selectableValues, contains(contains('Image favorites cache')));
      expect(selectableValues, contains(contains('5 files / 1.12 KB')));

      final copyBtn = find.text('Copy snapshot');
      await tester.ensureVisible(copyBtn);
      await tester.pump();
      await tester.tap(copyBtn);
      await tester.pump();
      expect(copiedText, isNotNull);
      expect(
        copiedText,
        contains('Browsing Disk Cache (cache/): 2 files, 300 B'),
      );
      expect(copiedText, contains('Download Staging: 1 files, 300 B'));
      expect(copiedText, contains('oat_primary: 1 files, 400 B'));
      expect(copiedText, contains('Cache Folder Total: 5 files, 1.12 KB'));
    },
  );

  testWidgets('late disk measurement after leaving the page is safe', (
    tester,
  ) async {
    final pending = Completer<CacheDiskBreakdown>();
    final key = GlobalKey<DebugPageState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DebugPage(
            key: key,
            cachePath: '/tmp/unused',
            measureDisk: (_) => pending.future,
          ),
        ),
      ),
    );
    final measuring = key.currentState!.refreshDiskSizes();
    await tester.pumpWidget(const SizedBox());
    pending.complete(
      const CacheDiskBreakdown(
        staging: (0, 0),
        imageDiskCache: (0, 0),
        other: (0, 0),
        otherEntries: {},
      ),
    );
    await measuring;
    expect(tester.takeException(), isNull);
  });
}
