import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/features/settings/settings_search_scope.dart';
import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/features/settings/keyword_blocking.dart';
import 'package:venera_unified/features/settings/content_levels.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'package:venera_unified/routing/app_navigation.dart';

class ExploreSettings extends StatefulWidget {
  const ExploreSettings({super.key});

  @override
  State<ExploreSettings> createState() => _ExploreSettingsState();
}

class _ExploreSettingsState extends State<ExploreSettings> {
  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      cacheExtent: SettingsSearchScope.cacheExtentOf(context),
      slivers: [
        SliverAppbar(title: Text("Explore".tl)),
        SelectSetting.preference(
          title: "Display mode of comic tile".tl,
          preference: DiscoveryPreferences.comicDisplayMode,
          optionTranslation: {"detailed": "Detailed".tl, "brief": "Brief".tl},
        ).toSliver(),
        SliderSetting.preference(
          title: "Size of comic tile".tl,
          preference: DiscoveryPreferences.comicTileScale,
        ).toSliver(),
        PopupWindowSetting(
          title: "Explore Pages".tl,
          builder: setExplorePagesWidget,
        ).toSliver(),
        PopupWindowSetting(
          title: "Category Pages".tl,
          builder: setCategoryPagesWidget,
        ).toSliver(),
        PopupWindowSetting(
          title: "Network Favorite Pages".tl,
          builder: setFavoritesPagesWidget,
        ).toSliver(),
        PopupWindowSetting(
          title: "Search Sources".tl,
          builder: setSearchSourcesWidget,
        ).toSliver(),
        SwitchSetting.preference(
          title: 'Show Explore and Categories shortcuts in search'.tl,
          subtitle:
              'Adds two shortcuts at the top of the search page. Off by default, and the page is unchanged while it is off.'
                  .tl,
          preference: DiscoveryPreferences.searchDiscoveryShortcuts,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Show favorite status on comic tile".tl,
          preference: DiscoveryPreferences.showFavoriteStatusOnTile,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Show history on comic tile".tl,
          preference: DiscoveryPreferences.showHistoryStatusOnTile,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Show search history clear button".tl,
          subtitle:
              'Show the clear (trash) button on the search history header.'.tl,
          preference: DiscoveryPreferences.showClearSearchHistoryButton,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Detailed search history".tl,
          subtitle:
              'Record each search with its source, filters and page, and reopen entries where you left off.'
                  .tl,
          preference: DiscoveryPreferences.searchHistoryDetailedMode,
        ).toSliver(),
        SwitchSetting.preference(
          title: 'Show detailed reading progress'.tl,
          subtitle:
              'Show saved chapter totals and pages in the current chapter. No extra network requests.'
                  .tl,
          preference: DiscoveryPreferences.showDetailedReadingProgress,
          onChanged: appNavigation.forceRebuild,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Show update status on comic tile".tl,
          preference: DiscoveryPreferences.showUpdateStatusOnTile,
        ).toSliver(),
        SelectSetting.preference(
          title: "Default chapter order".tl,
          preference: AppPreferences.chapterOrder,
          optionTranslation: {
            'source': "Source order".tl,
            'reverse': "Reversed source order".tl,
            'titleAscending': "Chapter title ascending".tl,
            'titleDescending': "Chapter title descending".tl,
          },
        ).toSliver(),
        SwitchSetting.preference(
          title: "Hide duplicate chapters".tl,
          preference: AppPreferences.hideDuplicateChapters,
        ).toSliver(),
        PopupWindowSetting(
          title: "Keyword blocking".tl,
          builder: () => const KeywordBlockingSettings(),
        ).toSliver(),
        PopupWindowSetting(
          title: "Content levels".tl,
          builder: () => const ContentLevelsSettings(),
        ).toSliver(),
        PopupWindowSetting(
          title: "Comment keyword blocking".tl,
          builder: () => const KeywordBlockingSettings(comments: true),
        ).toSliver(),
        SelectSetting.preference(
          title: "Default Search Target".tl,
          preference: DiscoveryPreferences.defaultSearchTarget,
          optionTranslation: {
            '_aggregated_': "Aggregated".tl,
            ...(() {
              var map = <String, String>{};
              for (var c in ComicSource.all()) {
                map[c.key] = c.name;
              }
              return map;
            }()),
          },
        ).toSliver(),
        SelectSetting.preference(
          title: "Auto Language Filters".tl,
          preference: DiscoveryPreferences.autoAddLanguageFilter,
          optionTranslation: {
            'none': "None".tl,
            'chinese': "Chinese",
            'english': "English",
            'japanese': "Japanese",
          },
        ).toSliver(),
        SelectSetting.preference(
          title: "Initial Page".tl,
          preference: DiscoveryPreferences.initialPage,
          optionTranslation: {
            '0': "Home Page".tl,
            '1': "Favorites Page".tl,
            '2': "Explore Page".tl,
            '3': "Categories Page".tl,
          },
        ).toSliver(),
        SelectSetting.preference(
          title: "Display mode of comic list".tl,
          preference: DiscoveryPreferences.comicListDisplayMode,
          optionTranslation: {
            "paging": "Paging".tl,
            "Continuous": "Continuous".tl,
          },
        ).toSliver(),
      ],
    );
  }
}

Widget setExplorePagesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    for (var page in c.explorePages) {
      pages[page.title] = page.title.ts(c.key);
    }
  }
  return MultiPagesFilter(
    title: "Explore Pages".tl,
    preference: DiscoveryPreferences.explorePages,
    pages: pages,
  );
}

Widget setCategoryPagesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    if (c.categoryData != null) {
      pages[c.categoryData!.key] = c.categoryData!.title;
    }
  }
  return MultiPagesFilter(
    title: "Category Pages".tl,
    preference: DiscoveryPreferences.categoryPages,
    pages: pages,
  );
}

Widget setFavoritesPagesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    if (c.favoriteData != null) {
      pages[c.favoriteData!.key] = c.favoriteData!.title;
    }
  }
  return MultiPagesFilter(
    title: "Network Favorite Pages".tl,
    preference: DiscoveryPreferences.favoritePages,
    pages: pages,
  );
}

Widget setSearchSourcesWidget() {
  var pages = <String, String>{};
  for (var c in ComicSource.all()) {
    if (c.searchPageData != null) {
      pages[c.key] = c.name;
    }
  }
  return MultiPagesFilter(
    title: "Search Sources".tl,
    preference: DiscoveryPreferences.searchSources,
    pages: pages,
  );
}
