import 'package:flutter_test/flutter_test.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/navigation_visibility.dart';

void main() {
  setUp(() {
    final store = GlobalPreferenceStore(appdata.settings);
    store.write(AppPreferences.navigationVisibility, const <String, String>{});
    store.write(AppPreferences.showHistoryNavigationEntry, false);
  });

  test(
    'all navigation entries default to visible and history entry is off',
    () {
      for (final entry in NavigationEntry.values) {
        expect(isNavigationEntryVisible(entry), isTrue);
      }
      expect(showHistoryNavigationEntry, isFalse);
    },
  );

  test('prevents hiding the last remaining primary navigation entry', () async {
    expect(
      await setNavigationEntryVisible(NavigationEntry.favorites, false),
      isTrue,
    );
    expect(
      await setNavigationEntryVisible(NavigationEntry.explore, false),
      isTrue,
    );
    expect(
      await setNavigationEntryVisible(NavigationEntry.categories, false),
      isTrue,
    );

    expect(canHideNavigationEntry(NavigationEntry.home), isFalse);
    expect(
      await setNavigationEntryVisible(NavigationEntry.home, false),
      isFalse,
    );
    expect(isNavigationEntryVisible(NavigationEntry.home), isTrue);

    // Enabling the history tab allows hiding Home as well.
    GlobalPreferenceStore(appdata.settings)
        .write(AppPreferences.showHistoryNavigationEntry, true);
    expect(canHideNavigationEntry(NavigationEntry.home), isTrue);
    expect(
      await setNavigationEntryVisible(NavigationEntry.home, false),
      isTrue,
    );
    expect(isNavigationEntryVisible(NavigationEntry.home), isFalse);
  });

  test(
    'falls back to showing home if persisted map hid every primary entry',
    () {
      GlobalPreferenceStore(appdata.settings).write(
        AppPreferences.navigationVisibility,
        {for (final entry in primaryNavigationEntries) entry.name: 'hidden'},
      );
      expect(isNavigationEntryVisible(NavigationEntry.home), isTrue);
    },
  );
}
