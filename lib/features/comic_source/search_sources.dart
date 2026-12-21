import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';

/// Enabled search sources in the user's configured order.
List<ComicSource> enabledSearchSources() {
  final enabled =
      GlobalPreferenceStore(
        appdata.settings,
      ).read(DiscoveryPreferences.searchSources) ??
      const <String>[];
  final seen = <String>{};
  return [
    for (final key in enabled)
      if (seen.add(key))
        if (ComicSource.find(key) case final source?)
          if (source.searchPageData != null) source,
  ];
}
