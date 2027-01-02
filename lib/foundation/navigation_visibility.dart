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

bool _isVisibleIn(
  Map<String, String> map,
  bool showHistory,
  NavigationEntry entry,
) {
  if (_isRawVisible(map, entry)) return true;
  if (entry == NavigationEntry.home && !showHistory) {
    final anyPrimary = primaryNavigationEntries.any(
      (candidate) => _isRawVisible(map, candidate),
    );
    if (!anyPrimary) return true;
  }
  return false;
}

int _visiblePrimaryCountIn(Map<String, String> map, bool showHistory) {
  var count = showHistory ? 1 : 0;
  for (final entry in primaryNavigationEntries) {
    if (_isRawVisible(map, entry)) count++;
  }
  return count;
}

bool _canHideIn(
  Map<String, String> map,
  bool showHistory,
  NavigationEntry entry,
) {
  if (!primaryNavigationEntries.contains(entry)) return true;
  if (!_isVisibleIn(map, showHistory, entry)) return true;
  return _visiblePrimaryCountIn(map, showHistory) > 1;
}

/// Returns whether [entry] should be shown in the shell navigation.
///
/// Guarantees at least one primary destination remains visible (falling back to
/// [NavigationEntry.home]) so [NaviPane] never renders an empty tab strip.
bool isNavigationEntryVisible(NavigationEntry entry) =>
    _isVisibleIn(_readVisibilityMap(), showHistoryNavigationEntry, entry);

/// Counts how many primary navigation destinations (including History when
/// enabled) are currently visible.
int visiblePrimaryDestinationCount() =>
    _visiblePrimaryCountIn(_readVisibilityMap(), showHistoryNavigationEntry);

/// Returns true when hiding [entry] is allowed without leaving the app with
/// zero primary navigation destinations.
bool canHideNavigationEntry(NavigationEntry entry) =>
    _canHideIn(_readVisibilityMap(), showHistoryNavigationEntry, entry);

Future<bool> setNavigationEntryVisible(NavigationEntry entry, bool visible) =>
    appdata.updateSettings((settings) {
      final store = GlobalPreferenceStore(settings);
      final map = store.read(AppPreferences.navigationVisibility);
      final showHistory = store.read(AppPreferences.showHistoryNavigationEntry);
      if (!visible && !_canHideIn(map, showHistory, entry)) return false;
      final next = Map<String, String>.from(map);
      if (visible) {
        next.remove(entry.name);
      } else {
        next[entry.name] = _hiddenMarker;
      }
      store.write(AppPreferences.navigationVisibility, next);
      return true;
    }, persistIfUnchanged: false);
