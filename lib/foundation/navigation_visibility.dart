import 'appdata.dart';
import 'application_preferences.dart';
import 'global_preference_store.dart';

/// Persisted navigation entry IDs, independent of display labels.
enum NavigationEntry {
  home,
  favorites,
  explore,
  categories,
  search,
  tasks,
  toolbox,
}

const primaryNavigationEntries = <NavigationEntry>[
  NavigationEntry.home,
  NavigationEntry.favorites,
  NavigationEntry.explore,
  NavigationEntry.categories,
];

const _hiddenMarker = 'hidden';

bool get showHistoryNavigationEntry =>
    GlobalPreferenceStore(appdata.settings)
        .read(AppPreferences.showHistoryNavigationEntry);

Map<String, String> _readVisibilityMap() =>
    GlobalPreferenceStore(appdata.settings)
        .read(AppPreferences.navigationVisibility);

bool _isRawVisible(Map<String, String> map, NavigationEntry entry) =>
    map[entry.name] != _hiddenMarker;

/// Returns whether [entry] should be shown in the shell navigation.
///
/// Guarantees at least one primary destination remains visible (falling back to
/// [NavigationEntry.home]) so [NaviPane] never renders an empty tab strip.
bool isNavigationEntryVisible(NavigationEntry entry) {
  final map = _readVisibilityMap();
  if (_isRawVisible(map, entry)) return true;
  if (entry == NavigationEntry.home && !showHistoryNavigationEntry) {
    final anyPrimary = primaryNavigationEntries.any(
      (candidate) => _isRawVisible(map, candidate),
    );
    if (!anyPrimary) return true;
  }
  return false;
}

/// Counts how many primary navigation destinations (including History when
/// enabled) are currently visible.
int visiblePrimaryDestinationCount() {
  final map = _readVisibilityMap();
  var count = showHistoryNavigationEntry ? 1 : 0;
  for (final entry in primaryNavigationEntries) {
    if (_isRawVisible(map, entry)) count++;
  }
  return count;
}

/// Returns true when hiding [entry] is allowed without leaving the app with
/// zero primary navigation destinations.
bool canHideNavigationEntry(NavigationEntry entry) {
  if (!primaryNavigationEntries.contains(entry)) return true;
  if (!isNavigationEntryVisible(entry)) return true;
  return visiblePrimaryDestinationCount() > 1;
}

Future<bool> setNavigationEntryVisible(
  NavigationEntry entry,
  bool visible,
) async {
  if (!visible && !canHideNavigationEntry(entry)) return false;
  final next = Map<String, String>.from(_readVisibilityMap());
  if (visible) {
    next.remove(entry.name);
  } else {
    next[entry.name] = _hiddenMarker;
  }
  GlobalPreferenceStore(appdata.settings)
      .write(AppPreferences.navigationVisibility, next);
  await appdata.saveData();
  return true;
}
