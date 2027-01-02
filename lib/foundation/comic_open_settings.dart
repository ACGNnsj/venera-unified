import 'appdata.dart';
import 'application_preferences.dart';
import 'comic_type.dart';
import 'global_preference_store.dart';

bool get readComicOnTap =>
    GlobalPreferenceStore(appdata.settings)
        .read(AppPreferences.directOpenComic);

/// Resolves tap behavior for favorites without conflicting with the global
/// [AppPreferences.directOpenComic] setting.
enum FavoriteOpenAction {
  followDefault,
  details,
  read;

  static FavoriteOpenAction get current {
    final store = GlobalPreferenceStore(appdata.settings);
    // Keep legacy `onClickFavorite` restricted to 'viewDetail'/'read' while
    // storing an explicit Details override separately in `favoriteOpenDetails`.
    return switch (store.read(FavoritePreferences.onClickFavorite)) {
      'read' => read,
      'viewDetail' when store.read(FavoritePreferences.favoriteOpenDetails) =>
        details,
      _ => followDefault,
    };
  }

  Future<void> save() {
    final store = GlobalPreferenceStore(appdata.settings);
    store.write(
      FavoritePreferences.onClickFavorite,
      this == read ? 'read' : 'viewDetail',
    );
    store.write(FavoritePreferences.favoriteOpenDetails, this == details);
    return appdata.saveData();
  }

  bool shouldRead(ComicType type) {
    if (type == ComicType.local || this == followDefault) return readComicOnTap;
    return this == read;
  }
}
