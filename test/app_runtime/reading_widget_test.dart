import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/app_runtime/reading_widget.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/favorite_item.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/history_model.dart';
import 'package:venera_unified/foundation/reading_widget_contract.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final updates = <Map<String, dynamic>>[];
  late Directory tempDir;

  setUp(() {
    updates.clear();
    tempDir = Directory.systemTemp.createTempSync('reading_widget_test_');
    GlobalPreferenceStore(appdata.settings)
        .write(AppPreferences.authorizationRequired, false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(readingWidgetChannel, (call) async {
          if (call.method == 'update') {
            updates.add(
              jsonDecode(call.arguments as String) as Map<String, dynamic>,
            );
            return null;
          }
          if (call.method == 'hasWidgets') {
            return call.arguments == 'history';
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(readingWidgetChannel, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('publishes snapshots for all four reading widget kinds', () async {
    final history = History.fromMap({
      'type': ComicType.local.value,
      'id': 'hist-1',
      'title': 'History Comic',
      'subtitle': 'Author',
      'cover': '',
      'time': DateTime(2026, 12, 30).millisecondsSinceEpoch,
      'ep': 3,
      'page': 12,
      'maxPage': 24,
    });
    final followed = FavoriteItemWithUpdateInfo(
      FavoriteItem(
        id: 'fav-1',
        name: 'Followed Comic',
        coverPath: '',
        author: 'Author',
        type: const ComicType(7),
        tags: const [],
      ),
      '2026-12-30',
      true,
      DateTime(2026, 12, 30, 8, 0).millisecondsSinceEpoch,
    );

    final service = ReadingWidgetService(
      recent: () => [history],
      following: () => [followed],
      local: () => const [],
      visible: (_) => true,
      dataPathProvider: () => tempDir.path,
    );

    await service.refresh(loadCovers: false);

    expect(updates.length, 4);
    final byKind = {for (final item in updates) item['kind'] as String: item};
    expect(byKind['history']!['locked'], false);
    final historyItems = byKind['history']!['items'] as List<dynamic>;
    expect(historyItems.length, 1);
    expect(historyItems.first['title'], 'History Comic');
    expect(historyItems.first['pageProgress'], 50);
    expect(
      historyItems.first['uri'],
      'venera-unified://reading-widget/read?id=hist-1&type=0',
    );

    final followingItems = byKind['following']!['items'] as List<dynamic>;
    expect(followingItems.length, 1);
    expect(followingItems.first['title'], 'Followed Comic');
    expect(followingItems.first['badge'], isNotEmpty);
  });

  test('redacts all widget snapshots when app lock is enabled', () async {
    GlobalPreferenceStore(appdata.settings)
        .write(AppPreferences.authorizationRequired, true);
    final history = History.fromMap({
      'type': ComicType.local.value,
      'id': 'hist-secret',
      'title': 'Private Comic',
      'subtitle': 'Author',
      'cover': '',
      'time': DateTime(2026, 12, 30).millisecondsSinceEpoch,
      'ep': 1,
      'page': 1,
    });

    final service = ReadingWidgetService(
      recent: () => [history],
      following: () => const [],
      local: () => const [],
      visible: (_) => true,
      dataPathProvider: () => tempDir.path,
    );

    await service.refresh(loadCovers: false);

    expect(updates.length, 4);
    for (final snapshot in updates) {
      expect(snapshot['locked'], true);
      expect(snapshot['items'], isEmpty);
    }
  });
}
