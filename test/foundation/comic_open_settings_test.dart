import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_open_settings.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';

void main() {
  late Directory tempDir;
  late Map<String, dynamic> previousSettings;

  setUp(() {
    tempDir = Directory.systemTemp.createTempSync('venera-comic-open-test-');
    App.dataPath = tempDir.path;
    previousSettings = jsonDecode(
      jsonEncode(appdata.toJson()['settings']),
    ) as Map<String, dynamic>;
    final store = GlobalPreferenceStore(appdata.settings);
    store.write(AppPreferences.directOpenComic, false);
    store.write(FavoritePreferences.onClickFavorite, 'viewDetail');
    store.write(FavoritePreferences.favoriteOpenDetails, false);
  });

  tearDown(() async {
    await appdata.saveData(false);
    previousSettings.forEach((key, value) => appdata.settings[key] = value);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('followDefault follows global directOpenComic setting', () {
    final store = GlobalPreferenceStore(appdata.settings);
    final remote = ComicType.fromKey('demo');

    expect(FavoriteOpenAction.current, FavoriteOpenAction.followDefault);
    expect(FavoriteOpenAction.current.shouldRead(remote), isFalse);

    store.write(AppPreferences.directOpenComic, true);
    expect(FavoriteOpenAction.current.shouldRead(remote), isTrue);
  });

  test('explicit details override stays in details even when directOpenComic is on', () async {
    final store = GlobalPreferenceStore(appdata.settings);
    final remote = ComicType.fromKey('demo');
    store.write(AppPreferences.directOpenComic, true);

    await FavoriteOpenAction.details.save();
    expect(FavoriteOpenAction.current, FavoriteOpenAction.details);
    expect(store.read(FavoritePreferences.onClickFavorite), 'viewDetail');
    expect(store.read(FavoritePreferences.favoriteOpenDetails), isTrue);
    expect(FavoriteOpenAction.current.shouldRead(remote), isFalse);
  });

  test(
    'explicit read always reads remote comics even when directOpenComic is off',
    () async {
      final remote = ComicType.fromKey('demo');
      await FavoriteOpenAction.read.save();
      expect(FavoriteOpenAction.current, FavoriteOpenAction.read);
      expect(FavoriteOpenAction.current.shouldRead(remote), isTrue);
    },
  );
}
