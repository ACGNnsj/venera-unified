import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sliver_tools/sliver_tools.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/flyout.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/components/loading.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/pop_up_widget.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/components/select.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/app_locale.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/foundation/global_state.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/routing/app_links.dart';
import 'package:venera_unified/routing/settings.dart';
import 'package:venera_unified/foundation/extensions.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

import 'package:venera_unified/features/comic_details/comic_details.dart';
import 'aggregated_search_page.dart';
import 'search_discovery_shortcuts.dart';
import 'search_history_entry.dart';
import 'search_result_page.dart';
import 'search_shortcuts.dart';
import 'search_tag_bar.dart';
import 'search_tag_query.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final SearchBarController controller;

  late List<String> searchSources;

  String searchTarget = "";

  SearchPageData get currentSearchPageData =>
      ComicSource.find(searchTarget)!.searchPageData!;

  bool aggregatedSearch = false;

  var focusNode = FocusNode();

  var options = <String>[];

  /// 标签输入框：与上方关键词框相互独立，都可空，至少填一个即可搜索
  var tagController = TextEditingController();

  /// 标签输入框焦点：点击 chips 区的「添加标签」时聚焦输入框
  var tagFocusNode = FocusNode();

  /// 已选标签（chips）：多个标签之间为 AND 语义
  var selectedTags = <String>[];

  void update() {
    setState(() {});
  }

  /// 组合搜索词：关键词与已选标签合并为 `keyword tag:xxx tag:yyy` 语法，
  /// 由搜索层（SearchQuery）解析后自动下推给实现了 tagSearch 的书源
  String buildSearchText() {
    return composeTagQuery(selectedTags, controller.text.trim());
  }

  /// 把标签输入框中的内容加入 chips（去重）
  void addTag() {
    final tag = tagController.text.trim().toLowerCase();
    if (tag.isEmpty) return;
    setState(() {
      if (!selectedTags.contains(tag)) selectedTags.add(tag);
    });
    tagController.clear();
    tagFocusNode.requestFocus();
  }

  /// 删除某个标签 chip
  void removeTag(int index) {
    if (index < 0 || index >= selectedTags.length) return;
    setState(() {
      selectedTags.removeAt(index);
    });
  }

  /// 收编关键词里手输的 `tag:` 词：加入 chips 并从关键词中移除
  void collectManualTags() {
    final manual = parseTagTokens(controller.text);
    if (manual.isEmpty) return;
    controller.text = stripTagTokens(controller.text);
    setState(() {
      for (final tag in manual) {
        if (!selectedTags.contains(tag)) selectedTags.add(tag);
      }
    });
  }

  /// Open a detailed-history record (new mode) with its saved source,
  /// filter options and page. Falls back to a keyword re-search when the
  /// saved source is gone.
  void openHistoryEntry(SearchHistoryEntry entry) {
    final source = ComicSource.find(entry.sourceKey);
    if (source?.searchPageData == null) {
      search(entry.keyword);
    } else {
      context
          .to(
            () => SearchResultPage(
              text: entry.keyword,
              sourceKey: entry.sourceKey,
              options: List<String>.from(entry.options),
              historyEntry: entry,
            ),
          )
          .then((_) => update());
    }
  }

  void search([String? text]) {
    // text == null：来自搜索框 → 先收编手输的 `tag:` 词，再组合已选标签；
    // text != null：来自搜索历史点击 → 直接用历史词（本身可能已含 tag: 语法）
    if (text == null) {
      collectManualTags();
    }
    var keyword = text ?? buildSearchText();
    // 关键词与标签都为空时不发起搜索
    if (keyword.removeAllBlank.isEmpty) {
      return;
    }
    if (aggregatedSearch) {
      context
          .to(() => AggregatedSearchPage(keyword: keyword))
          .then((_) => update());
    } else {
      context
          .to(
            () => SearchResultPage(
              text: keyword,
              sourceKey: searchTarget,
              options: options,
            ),
          )
          .then((_) => update());
    }
  }

  var suggestions = <Pair<String, TranslationType>>[];

  bool canHandleUrl(String text) {
    if (!text.isURL) return false;
    for (var source in ComicSource.all()) {
      if (source.linkHandler != null) {
        var uri = Uri.parse(text);
        if (source.linkHandler!.domains.contains(uri.host)) {
          return true;
        }
      }
    }
    return false;
  }

  void findSuggestions() {
    var text = controller.text.split(" ").last;
    var suggestions = this.suggestions;

    suggestions.clear();

    if (canHandleUrl(controller.text)) {
      suggestions.add(Pair("**URL**", TranslationType.other));
    } else {
      var text = controller.text;

      for (var comicSource in ComicSource.all()) {
        if (comicSource.idMatcher?.hasMatch(text) ?? false) {
          suggestions.add(
            Pair("**${comicSource.key}**", TranslationType.other),
          );
        }
      }
    }

    if (!ComicSource.find(searchTarget)!.enableTagsSuggestions) {
      update();
      return;
    }

    bool check(String text, String key, String value) {
      if (text.removeAllBlank == "") {
        return false;
      }
      if (key.length >= text.length && key.substring(0, text.length) == text ||
          (key.contains(" ") &&
              key.split(" ").last.length >= text.length &&
              key.split(" ").last.substring(0, text.length) == text)) {
        return true;
      } else if (value.length >= text.length && value.contains(text)) {
        return true;
      }
      return false;
    }

    void find(Map<String, String> map, TranslationType type) {
      for (var element in map.entries) {
        if (suggestions.length > 100) {
          break;
        }
        if (check(text, element.key, element.value)) {
          suggestions.add(Pair(element.key, type));
        }
      }
    }

    find(TagsTranslation.femaleTags, TranslationType.female);
    find(TagsTranslation.maleTags, TranslationType.male);
    find(TagsTranslation.parodyTags, TranslationType.parody);
    find(TagsTranslation.characterTranslations, TranslationType.character);
    find(TagsTranslation.otherTags, TranslationType.other);
    find(TagsTranslation.mixedTags, TranslationType.mixed);
    find(TagsTranslation.languageTranslations, TranslationType.language);
    find(TagsTranslation.artistTags, TranslationType.artist);
    find(TagsTranslation.groupTags, TranslationType.group);
    find(TagsTranslation.cosplayerTags, TranslationType.cosplayer);
    update();
  }

  @override
  void initState() {
    findSearchSources();
    var defaultSearchTarget = GlobalPreferenceStore(
      appdata.settings,
    ).read(DiscoveryPreferences.defaultSearchTarget);
    if (defaultSearchTarget == "_aggregated_") {
      aggregatedSearch = true;
    } else if (defaultSearchTarget != null &&
        searchSources.contains(defaultSearchTarget)) {
      searchTarget = defaultSearchTarget;
    }
    controller = SearchBarController(onSearch: search);
    appdata.settings.addListener(updateSearchSourcesIfNeeded);
    super.initState();
  }

  @override
  void dispose() {
    focusNode.dispose();
    tagFocusNode.dispose();
    tagController.dispose();
    appdata.settings.removeListener(updateSearchSourcesIfNeeded);
    super.dispose();
  }

  void findSearchSources() {
    var all = ComicSource.all()
        .where((e) => e.searchPageData != null)
        .map((e) => e.key)
        .toList();
    var settings =
        GlobalPreferenceStore(
          appdata.settings,
        ).read(DiscoveryPreferences.searchSources) ??
        const <String>[];
    var sources = <String>[];
    for (var source in settings) {
      if (all.contains(source)) {
        sources.add(source);
      }
    }
    searchSources = sources;
    if (!searchSources.contains(searchTarget)) {
      searchTarget = searchSources.firstOrNull ?? "";
    }
  }

  void updateSearchSourcesIfNeeded() {
    var old = searchSources;
    findSearchSources();
    if (old.isEqualTo(searchSources)) {
      return;
    }
    setState(() {});
  }

  void manageSearchSources() {
    showPopUpWidget(appNavigation.rootContext, setSearchSourcesWidget());
  }

  Widget buildEmpty() {
    var msg = "No Search Sources".tl;
    msg += '\n';
    VoidCallback onTap;
    if (ComicSource.isEmpty) {
      msg += "Please add some sources".tl;
      onTap = () {
        context.to(() => ComicSourcePage());
      };
    } else {
      msg += "Please check your settings".tl;
      onTap = manageSearchSources;
    }
    return NetworkError(
      message: msg,
      retry: onTap,
      withAppbar: true,
      buttonText: "Manage".tl,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (searchSources.isEmpty) {
      return buildEmpty();
    }
    return Scaffold(
      body: SmoothCustomScrollView(slivers: buildSlivers().toList()),
    );
  }

  Iterable<Widget> buildSlivers() sync* {
    yield SliverSearchBar(
      controller: controller,
      onChanged: (s) {
        findSuggestions();
      },
      focusNode: focusNode,
    );
    if (suggestions.isNotEmpty) {
      yield buildSuggestions(context);
    } else {
      yield buildSearchTarget();
      yield SliverAnimatedPaintExtent(
        duration: const Duration(milliseconds: 200),
        child: buildSearchOptions(),
      );
      yield buildTagInput();
      yield const SearchDiscoveryShortcutsSliver();
      yield const SearchShortcutsSliver();
      yield _SearchHistory(search, openEntry: openHistoryEntry);
    }
  }

  Widget buildSearchTarget() {
    var sources = searchSources.map((e) => ComicSource.find(e)!).toList();
    return SliverToBoxAdapter(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.search),
              title: Text("Search in".tl),
              trailing: IconButton(
                icon: const Icon(Icons.settings),
                onPressed: manageSearchSources,
              ),
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: sources.map((e) {
                return OptionChip(
                  text: e.name,
                  isSelected: searchTarget == e.key || aggregatedSearch,
                  onTap: () {
                    if (aggregatedSearch) return;
                    setState(() {
                      searchTarget = e.key;
                      useDefaultOptions();
                    });
                  },
                );
              }).toList(),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text("Aggregated Search".tl),
              leading: Checkbox(
                value: aggregatedSearch,
                onChanged: (value) {
                  setState(() {
                    aggregatedSearch = value ?? false;
                  });
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void useDefaultOptions() {
    final searchOptions = currentSearchPageData.searchOptions ?? [];
    options = searchOptions.map((e) => e.defaultValue).toList();
  }

  Widget buildSearchOptions() {
    if (aggregatedSearch) {
      return const SliverToBoxAdapter(child: SizedBox());
    }

    var children = <Widget>[];

    final searchOptions = currentSearchPageData.searchOptions ?? [];
    if (searchOptions.length != options.length) {
      useDefaultOptions();
    }
    if (searchOptions.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox());
    }
    for (int i = 0; i < searchOptions.length; i++) {
      final option = searchOptions[i];
      children.add(
        SearchOptionWidget(
          option: option,
          value: options[i],
          onChanged: (value) {
            options[i] = value;
            update();
          },
          sourceKey: searchTarget,
        ),
      );
    }

    return SliverToBoxAdapter(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      ),
    );
  }

  Widget buildTagInput() {
    return SliverToBoxAdapter(
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(contentPadding: EdgeInsets.zero, title: Text("Tag".tl)),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: tagController,
                    focusNode: tagFocusNode,
                    decoration: InputDecoration(
                      hintText: "Tag (Optional)".tl,
                      isDense: true,
                      border: const OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => addTag(),
                  ),
                ),
                IconButton(icon: const Icon(Icons.add), onPressed: addTag),
              ],
            ),
            if (selectedTags.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SearchTagBar(
                  labels: selectedTags,
                  onRemove: removeTag,
                  onAdd: () => tagFocusNode.requestFocus(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget buildSuggestions(BuildContext context) {
    bool check(String text, String key, String value) {
      if (text.removeAllBlank == "") {
        return false;
      }
      if (key.length >= text.length && key.substring(0, text.length) == text ||
          (key.contains(" ") &&
              key.split(" ").last.length >= text.length &&
              key.split(" ").last.substring(0, text.length) == text)) {
        return true;
      } else if (value.length >= text.length && value.contains(text)) {
        return true;
      }
      return false;
    }

    void onSelected(String text, TranslationType? type) {
      var words = controller.text.split(" ");
      if (words.length >= 2 &&
          check(
            "${words[words.length - 2]} ${words[words.length - 1]}",
            text,
            text.translateTagsToCN,
          )) {
        controller.text = controller.text.replaceLast(
          "${words[words.length - 2]} ${words[words.length - 1]}",
          "",
        );
      } else {
        controller.text = controller.text.replaceLast(
          words[words.length - 1],
          "",
        );
      }
      final source = ComicSource.find(searchTarget);
      String insert;
      if (source?.onTagSuggestionSelected != null) {
        insert = source!.onTagSuggestionSelected!(type?.name ?? '', text);
      } else {
        var t = text;
        if (t.contains(' ')) t = "'$t'";
        insert = type != null ? "${type.name}:$t" : t;
      }
      controller.text += "$insert ";
      suggestions.clear();
      update();
      focusNode.requestFocus();
    }

    bool showMethod = MediaQuery.of(context).size.width < 600;
    bool showTranslation = appLocale.languageCode == "zh";
    Widget buildItem(Pair<String, TranslationType> value) {
      if (value.left == "**URL**") {
        return ListTile(
          leading: const Icon(Icons.link),
          title: Text("Open link".tl),
          subtitle: Text(
            controller.text,
            maxLines: 1,
            overflow: TextOverflow.fade,
          ),
          trailing: const Icon(Icons.arrow_right),
          onTap: () {
            setState(() {
              suggestions.clear();
            });
            handleAppLink(Uri.parse(controller.text));
          },
        );
      }

      if (RegExp(r"^\*\*.*\*\*$").hasMatch(value.left)) {
        var key = value.left.substring(2, value.left.length - 2);
        var comicSource = ComicSource.find(key);
        if (comicSource == null) {
          return const SizedBox();
        }
        return ListTile(
          leading: const Icon(Icons.link),
          title: Text("${"Open comic".tl}: ${comicSource.name}"),
          subtitle: Text(
            controller.text,
            maxLines: 1,
            overflow: TextOverflow.fade,
          ),
          trailing: const Icon(Icons.arrow_right),
          onTap: () {
            context.to(() => ComicPage(sourceKey: key, id: controller.text));
          },
        );
      }

      var subTitle = TagsTranslation.translationTagWithNamespace(
        value.left,
        value.right.name,
      );
      return ListTile(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Expanded(child: Text(value.left)),
            if (!showMethod) const SizedBox(width: 12),
            if (!showMethod && showTranslation)
              Text(
                subTitle,
                style: TextStyle(
                  fontSize: 14,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
          ],
        ),
        subtitle: (showMethod && showTranslation) ? Text(subTitle) : null,
        trailing: Text(value.right.name, style: const TextStyle(fontSize: 13)),
        onTap: () => onSelected(value.left, value.right),
      );
    }

    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            leading: const Icon(Icons.hub_outlined),
            title: Text("Suggestions".tl),
            trailing: Tooltip(
              message: "Clear".tl,
              child: IconButton(
                icon: const Icon(Icons.clear_all),
                onPressed: () {
                  suggestions.clear();
                  update();
                },
              ),
            ),
          ),
        ),
        SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            return buildItem(suggestions[index]);
          }, childCount: suggestions.length),
        ),
      ],
    );
  }
}

class SearchOptionWidget extends StatelessWidget {
  const SearchOptionWidget({
    super.key,
    required this.option,
    required this.value,
    required this.onChanged,
    required this.sourceKey,
  });

  final SearchOptions option;

  final String value;

  final void Function(String) onChanged;

  final String sourceKey;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(option.label.ts(sourceKey)),
        ),
        if (option.type == 'select')
          Wrap(
            runSpacing: 8,
            spacing: 8,
            children: option.options.entries.map((e) {
              return OptionChip(
                text: e.value.ts(sourceKey),
                isSelected: value == e.key,
                onTap: () {
                  onChanged(e.key);
                },
              );
            }).toList(),
          ),
        if (option.type == 'multi-select')
          Wrap(
            runSpacing: 8,
            spacing: 8,
            children: option.options.entries.map((e) {
              return OptionChip(
                text: e.value.ts(sourceKey),
                isSelected: (jsonDecode(value) as List).contains(e.key),
                onTap: () {
                  var list = jsonDecode(value) as List;
                  if (list.contains(e.key)) {
                    list.remove(e.key);
                  } else {
                    list.add(e.key);
                  }
                  onChanged(jsonEncode(list));
                },
              );
            }).toList(),
          ),
        if (option.type == 'dropdown')
          Select(
            current: option.options[value],
            values: option.options.values.toList(),
            onTap: (index) {
              onChanged(option.options.keys.elementAt(index));
            },
            minWidth: 96,
          ),
      ],
    );
  }
}

class _SearchHistory extends StatefulWidget {
  const _SearchHistory(this.search, {required this.openEntry});

  final void Function(String) search;
  final void Function(SearchHistoryEntry) openEntry;

  @override
  State<_SearchHistory> createState() => _SearchHistoryState();
}

class _SearchHistoryState extends State<_SearchHistory> {
  bool _saving = false;

  Future<bool> _editHistory(Future<void> Function() edit) async {
    if (_saving || !mounted) return false;
    setState(() => _saving = true);
    try {
      await edit();
      return true;
    } catch (error, stack) {
      Log.error('Search history', error, stack);
      if (mounted) context.showMessage(message: error.toString());
      return false;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == 0) {
          return const SizedBox(height: 16);
        }
        if (index == 1) {
          return ListTile(
            leading: const Icon(Icons.history),
            contentPadding: EdgeInsets.zero,
            title: Text("Search History".tl),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Tooltip(
                  message: "Detailed search history".tl,
                  child: IconButton(
                    icon: Icon(
                      _detailed ? Icons.manage_history : Icons.history,
                    ),
                    onPressed: () => _setDetailed(!_detailed),
                  ),
                ),
                if (_showClear)
                  Flyout(
                    flyoutBuilder: (context) {
                      var saving = false;
                      return StatefulBuilder(
                        builder: (context, update) => FlyoutContent(
                          title: "Clear Search History".tl,
                          actions: [
                            FilledButton(
                              onPressed: saving
                                  ? null
                                  : () async {
                                      final route = ModalRoute.of(context);
                                      update(() => saving = true);
                                      final saved = await _editHistory(
                                        _clearAll,
                                      );
                                      if (saved &&
                                          context.mounted &&
                                          route?.isCurrent != false) {
                                        context.pop();
                                      }
                                      if (context.mounted) {
                                        update(() => saving = false);
                                      }
                                    },
                              child: saving
                                  ? const SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    )
                                  : Text("Clear".tl),
                            ),
                          ],
                        ),
                      );
                    },
                    child: Builder(
                      builder: (context) {
                        return Tooltip(
                          message: "Clear".tl,
                          child: IconButton(
                            icon: const Icon(Icons.clear_all),
                            onPressed: () {
                              context
                                  .findAncestorStateOfType<FlyoutState>()!
                                  .show();
                            },
                          ),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        }
        if (_detailed) {
          return buildEntryItem(_entries[index - 2]);
        }
        return buildItem(index - 2);
      }, childCount: 2 + _itemCount),
    ).sliverPaddingHorizontal(16);
  }

  bool get _detailed => GlobalPreferenceStore(
    appdata.settings,
  ).read(DiscoveryPreferences.searchHistoryDetailedMode);

  bool get _showClear => GlobalPreferenceStore(
    appdata.settings,
  ).read(DiscoveryPreferences.showClearSearchHistoryButton);

  int get _itemCount => _detailed
      ? readSearchHistoryEntries().length
      : appdata.searchHistory.length;

  List<SearchHistoryEntry> get _entries => readSearchHistoryEntries();

  Future<void> _setDetailed(bool value) async {
    await appdata.updateSettings((settings) {
      settings[DiscoveryPreferences.searchHistoryDetailedMode.key] = value;
    });
    if (mounted) setState(() {});
  }

  Future<void> _clearAll() async {
    await appdata.clearSearchHistory();
    await clearSearchHistoryEntries();
  }

  Widget buildEntryItem(SearchHistoryEntry entry) {
    final sourceLabel = entry.sourceName.isNotEmpty
        ? entry.sourceName
        : entry.sourceKey;
    final subtitle = entry.page > 1
        ? '$sourceLabel · P${entry.page}'
        : sourceLabel;
    void showMenu(
      BuildContext context,
      MenuRouteController menus,
      Offset offset,
    ) {
      menus.show(context, offset, [
        MenuEntry(
          icon: Icons.copy,
          text: 'Copy'.tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: entry.keyword));
          },
        ),
        MenuEntry(
          icon: Icons.delete,
          text: 'Delete'.tl,
          onClick: () async {
            await _editHistory(() => removeSearchHistoryEntry(entry));
          },
        ),
      ]);
    }

    return ContextMenuRegion(
      identity: entry.identity,
      builder: (context, menus) {
        return ClickInkWell(
          onTap: () {
            widget.openEntry(entry);
          },
          onLongPress: () {
            var renderBox = context.findRenderObject() as RenderBox;
            var offset = renderBox.localToGlobal(Offset.zero);
            showMenu(
              context,
              menus,
              Offset(
                offset.dx + renderBox.size.width / 2 - 121,
                offset.dy + renderBox.size.height - 8,
              ),
            );
          },
          onSecondaryTapUp: (details) {
            showMenu(context, menus, details.globalPosition);
          },
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.colorScheme.outlineVariant,
                  width: 2,
                ),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(entry.keyword, style: ts.s14),
                const SizedBox(height: 2),
                Text(subtitle, style: ts.s12),
              ],
            ),
          ),
        ).paddingBottom(8).paddingHorizontal(4);
      },
    );
  }

  Widget buildItem(int index) {
    final keyword = appdata.searchHistory[index];
    void showMenu(
      BuildContext context,
      MenuRouteController menus,
      Offset offset,
    ) {
      menus.show(context, offset, [
        MenuEntry(
          icon: Icons.copy,
          text: 'Copy'.tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: keyword));
          },
        ),
        MenuEntry(
          icon: Icons.delete,
          text: 'Delete'.tl,
          onClick: () async {
            await _editHistory(() => appdata.removeSearchHistory(keyword));
          },
        ),
      ]);
    }

    return ContextMenuRegion(
      identity: keyword,
      builder: (context, menus) {
        return ClickInkWell(
          onTap: () {
            widget.search(keyword);
          },
          onLongPress: () {
            var renderBox = context.findRenderObject() as RenderBox;
            var offset = renderBox.localToGlobal(Offset.zero);
            showMenu(
              context,
              menus,
              Offset(
                offset.dx + renderBox.size.width / 2 - 121,
                offset.dy + renderBox.size.height - 8,
              ),
            );
          },
          onSecondaryTapUp: (details) {
            showMenu(context, menus, details.globalPosition);
          },
          child: Container(
            decoration: BoxDecoration(
              // color: context.colorScheme.surfaceContainer,
              border: Border(
                left: BorderSide(
                  color: context.colorScheme.outlineVariant,
                  width: 2,
                ),
              ),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Text(keyword, style: ts.s14),
          ),
        ).paddingBottom(8).paddingHorizontal(4);
      },
    );
  }
}
