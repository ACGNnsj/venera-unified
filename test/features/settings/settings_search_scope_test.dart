import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/settings/settings_search_index.dart';
import 'package:venera_unified/features/settings/data_sync_schedule_fields.dart';
import 'package:venera_unified/features/settings/settings_search_scope.dart';
import 'package:venera_unified/foundation/sync_configuration.dart';

void main() {
  group('collectHighlightIndices', () {
    test('highlights multi-token case-insensitive matches', () {
      final indices = collectHighlightIndices('Auto Sync Data', 'sync data');
      expect(indices, equals({5, 6, 7, 8, 10, 11, 12, 13}));
    });

    test('returns empty set for blank query', () {
      expect(collectHighlightIndices('Proxy', '   '), isEmpty);
    });
  });

  group('SettingsSearchTarget', () {
    test('claims once, invokes onHandled once, and respects expire', () {
      var handledCount = 0;
      final target = SettingsSearchTarget(
        categoryIndex: 5,
        titleKey: 'Cache Size',
        token: 1,
        onHandled: () => handledCount++,
      );
      expect(target.isHandled, isFalse);
      expect(target.claim(), isTrue);
      expect(target.isHandled, isTrue);
      expect(handledCount, equals(1));
      expect(target.claim(), isFalse);
      target.expire();
      expect(handledCount, equals(1));

      var expiredCount = 0;
      final expired = SettingsSearchTarget(
        categoryIndex: 5,
        titleKey: 'Cache Size',
        token: 2,
        onHandled: () => expiredCount++,
      )..expire();
      expect(expired.isHandled, isTrue);
      expect(expiredCount, equals(1));
      expect(expired.claim(), isFalse);
      expect(expiredCount, equals(1));
    });
  });

  group('collectAliasMatchedTitles', () {
    test('collects entries without direct localized substring match', () {
      const entries = [
        SettingsSearchEntry('Proxy', 6, keywords: ['vpn', 'socks']),
        SettingsSearchEntry('Language', 5, keywords: ['locale']),
      ];
      final map = collectAliasMatchedTitles(entries, 'socks');
      expect(map[6], contains('Proxy'));
      expect(map[5], contains('Language'));

      final direct = collectAliasMatchedTitles(entries, 'proxy');
      expect(direct[6], isNull);
    });
  });

  group('SettingsHighlightedText', () {
    testWidgets('highlights matching substring in orange', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsSearchScope(
              query: 'cache',
              child: SettingsHighlightedText(text: 'Clear Cache'),
            ),
          ),
        ),
      );

      final rich = tester.widget<Text>(find.byType(Text));
      final span = rich.textSpan! as TextSpan;
      final highlighted = span.children!
          .whereType<TextSpan>()
          .where((s) => s.style?.color == Colors.orange.shade800)
          .map((s) => s.text)
          .toList();
      expect(highlighted, equals(['Cache']));
    });

    testWidgets('highlights whole title when alias-matched in category', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SettingsSearchScope(
              query: 'vpn',
              aliasMatchedTitles: {
                6: {'Proxy'},
              },
              child: SettingsCategoryScope(
                categoryIndex: 6,
                child: SettingsHighlightedText(text: 'Proxy'),
              ),
            ),
          ),
        ),
      );

      final widget = tester.widget<Text>(find.text('Proxy'));
      expect(widget.style?.color, equals(Colors.orange.shade800));
    });

    testWidgets('jumps scroll view to off-screen matched setting once', (
      tester,
    ) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final target = SettingsSearchTarget(
        categoryIndex: 5,
        titleKey: 'Target Setting',
        token: 1,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 400,
              child: SettingsSearchScope(
                query: 'target',
                target: target,
                child: SettingsCategoryScope(
                  categoryIndex: 5,
                  child: SmoothCustomScrollView(
                    controller: controller,
                    cacheExtent: 10000,
                    slivers: [
                      SliverList(
                        delegate: SliverChildListDelegate([
                          for (var i = 0; i < 30; i++)
                            SizedBox(height: 60, child: Text('Item $i')),
                          const SizedBox(
                            height: 60,
                            child: SettingsHighlightedText(
                              text: 'Target Setting',
                            ),
                          ),
                          for (var i = 0; i < 10; i++)
                            SizedBox(height: 60, child: Text('Tail $i')),
                        ]),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      expect(target.isHandled, isTrue);
      expect(controller.offset, greaterThan(1000));
    });

    testWidgets(
      'highlights Sync mode label inside DataSyncScheduleFields popup scope',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsSearchScope(
                query: 'sync mode',
                child: SettingsCategoryScope(
                  categoryIndex: 5,
                  child: DataSyncScheduleFields(
                    mode: DataSyncMode.realtime,
                    minutes: 30,
                    onModeChanged: (_) {},
                    onIntervalChanged: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );

        final richTexts = tester.widgetList<Text>(
          find.descendant(
            of: find.byType(DataSyncScheduleFields),
            matching: find.byType(Text),
          ),
        );
        final hasOrangeHighlight = richTexts.any((widget) {
          final span = widget.textSpan;
          if (span is! TextSpan) return false;
          return (span.children ?? const <InlineSpan>[]).any((child) {
            if (child is! TextSpan) return false;
            final color = child.style?.color;
            return color == Colors.orange.shade800 ||
                color == Colors.orange.shade400;
          });
        });
        expect(hasOrangeHighlight, isTrue);
      },
    );
  });
}
