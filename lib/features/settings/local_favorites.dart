import 'package:venera_unified/components/select.dart';
import 'package:venera_unified/components/settings_save_state.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/comic_open_settings.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/features/settings/settings_search_scope.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/features/favorites/favorite_folder_browser.dart';
import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/features/settings/settings_task_presenter.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

class LocalFavoritesSettings extends StatefulWidget {
  const LocalFavoritesSettings({super.key});

  @override
  State<LocalFavoritesSettings> createState() => _LocalFavoritesSettingsState();
}

class _LocalFavoritesSettingsState
    extends SettingsSaveState<LocalFavoritesSettings> {
  final _tasks = SettingsTaskPresenter();
  @override
  Widget build(BuildContext context) {
    final manager = FavoritesScope.read(context);
    return protectSettings(
      ListenableBuilder(
        listenable: manager,
        builder: (context, _) {
          final tree = manager.folderTree;
          return SmoothCustomScrollView(
            cacheExtent: SettingsSearchScope.cacheExtentOf(context),
            slivers: [
              SliverAppbar(title: Text("Local Favorites".tl)),
              settingsSaveStatus.toSliver(),
              SwitchSetting.preference(
                title: "Show local favorites before network favorites".tl,
                preference: FavoritePreferences.localFavoritesFirst,
              ).toSliver(),
              SwitchSetting.preference(
                title: "Auto close favorite panel after operation".tl,
                preference: FavoritePreferences.autoCloseFavoritePanel,
              ).toSliver(),
              SelectSetting.preference(
                title: "Add new favorite to".tl,
                preference: FavoritePreferences.newFavoriteAddTo,
                optionTranslation: {"start": "Start".tl, "end": "End".tl},
              ).toSliver(),
              SelectSetting.preference(
                title: "Move favorite after reading".tl,
                preference: FavoritePreferences.moveFavoriteAfterRead,
                optionTranslation: {
                  "none": "None".tl,
                  "end": "End".tl,
                  "start": "Start".tl,
                },
              ).toSliver(),
              SelectSetting.preference(
                title: "Quick Favorite".tl,
                preference: FavoritePreferences.quickFavorite,
                help: "Long press on the favorite button to quickly add to this folder"
                    .tl,
                optionTranslation: {
                  for (var e in tree.flattened) e.name: tree.label(e.name),
                },
                selectorBuilder: (context, value, onChanged) =>
                    FavoriteFolderSelect(
                      tree: tree,
                      current: tree.named(value ?? '')?.name,
                      allowRoot: true,
                      nullLabel: 'None'.tl,
                      onChanged: onChanged,
                    ),
              ).toSliver(),
              CallbackSetting(
                title: "Delete all unavailable local favorite items".tl,
                callback: () async {
                  var count = 0;
                  await _tasks.run(
                    context,
                    task: (_) async {
                      final local = LocalManager();
                      count = await FavoritesScope.read(context).removeInvalid(
                        localComicExists: (id) =>
                            local.find(id, ComicType.local) != null,
                      );
                      return null;
                    },
                    errorMessage: "Error".tl,
                    onSuccess: () => context.showMessage(
                      message: "Deleted @a favorite items".tlParams({
                        'a': count,
                      }),
                    ),
                  );
                },
                actionTitle: 'Delete'.tl,
              ).toSliver(),
              ListenableBuilder(
                listenable: appdata.settings,
                builder: (context, _) => LayoutBuilder(
                  builder: (context, constraints) {
                    final selector = Select(
                      current: switch (FavoriteOpenAction.current) {
                        FavoriteOpenAction.followDefault => "Follow default".tl,
                        FavoriteOpenAction.details => "View Detail".tl,
                        FavoriteOpenAction.read => "Read".tl,
                      },
                      values: [
                        "Follow default".tl,
                        "View Detail".tl,
                        "Read".tl,
                      ],
                      onTap: (index) {
                        final action = FavoriteOpenAction.values[index];
                        saveSetting('favoriteOpenAction', action.save);
                      },
                    );
                    if (constraints.maxWidth < 450) {
                      return ListTile(
                        title: SettingsHighlightedText(
                          text: "Click favorite".tl,
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: selector,
                          ),
                        ),
                      );
                    }
                    return ListTile(
                      title: SettingsHighlightedText(text: "Click favorite".tl),
                      trailing: selector,
                    );
                  },
                ),
              ).toSliver(),
            ],
          );
        },
      ),
    );
  }
}
