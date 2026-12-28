import 'package:flutter/material.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/components/layout.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/settings/about.dart';
import 'package:venera_unified/features/settings/appearance.dart';
import 'package:venera_unified/features/settings/local_favorites.dart';
import 'package:venera_unified/features/settings/debug.dart';
import 'package:venera_unified/features/settings/network.dart';
import 'package:venera_unified/features/settings/explore_settings.dart';
import 'package:venera_unified/features/settings/app.dart';
import 'package:venera_unified/features/settings/reader.dart';
import 'package:venera_unified/features/settings/settings_search_index.dart';
import 'package:venera_unified/features/settings/settings_search_scope.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({this.initialPage = -1, super.key});

  final int initialPage;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int currentPage = -1;

  final _searchController = TextEditingController();
  String _searchQuery = '';
  String _cachedSearchLocale = '';
  String _cachedSearchQuery = '';
  List<SettingsSearchEntry> _cachedSearchResults = const [];
  Map<int, Set<String>> _cachedAliasMatchedTitles = const {};
  int _searchJumpToken = 0;
  SettingsSearchTarget? _searchTarget;

  String _currentSearchLocaleKey() {
    final locale = Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? '';
    final appLang = appdata.settings['language']?.toString() ?? '';
    return '$locale|$appLang';
  }

  void _ensureSearchCache() {
    final localeKey = _currentSearchLocaleKey();
    if (_cachedSearchLocale == localeKey &&
        _cachedSearchQuery == _searchQuery) {
      return;
    }
    _cachedSearchLocale = localeKey;
    _cachedSearchQuery = _searchQuery;
    if (_searchQuery.trim().isEmpty) {
      _cachedSearchResults = const [];
      _cachedAliasMatchedTitles = const {};
      return;
    }
    _cachedSearchResults = matchSettingsSearch(_searchQuery);
    _cachedAliasMatchedTitles = collectAliasMatchedTitles(
      _cachedSearchResults,
      _searchQuery,
    );
  }

  void _scheduleTargetExpire(SettingsSearchTarget target, int remainingFrames) {
    if (target.isHandled) return;
    if (remainingFrames <= 0) {
      target.expire();
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduleTargetExpire(target, remainingFrames - 1);
    });
  }

  ColorScheme get colors => Theme.of(context).colorScheme;

  bool get enableTwoViews => context.width > 720;

  final categories = <String>[
    "Explore",
    "Reading",
    "Reading statistics",
    "Appearance",
    "Local Favorites",
    "APP",
    "Network",
    "About",
    "Debug",
  ];

  final icons = <IconData>[
    Icons.explore,
    Icons.book,
    Icons.query_stats,
    Icons.color_lens,
    Icons.collections_bookmark_rounded,
    Icons.apps,
    Icons.public,
    Icons.info,
    Icons.bug_report,
  ];

  @override
  void initState() {
    currentPage = widget.initialPage;
    super.initState();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Material(child: buildBody());
  }

  Widget buildBody() {
    _ensureSearchCache();
    if (enableTwoViews) {
      return Row(
        children: [
          SizedBox(width: 280, height: double.infinity, child: buildLeft()),
          Container(
            height: double.infinity,
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: context.colorScheme.outlineVariant,
                  width: 0.6,
                ),
              ),
            ),
          ),
          Expanded(
            child: SettingsSearchScope(
              query: _searchQuery,
              target: _searchTarget,
              aliasMatchedTitles: _cachedAliasMatchedTitles,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (child, animation) {
                  return LayoutBuilder(
                    builder: (context, constrains) {
                      return AnimatedBuilder(
                        animation: animation,
                        builder: (context, _) {
                          var width = constrains.maxWidth;
                          var value = animation.isForwardOrCompleted
                              ? 1 - animation.value
                              : 1;
                          var left = width * value;
                          return Stack(
                            children: [
                              Positioned(
                                top: 0,
                                bottom: 0,
                                left: left,
                                width: width,
                                child: child,
                              ),
                            ],
                          );
                        },
                      );
                    },
                  );
                },
                child: buildRight(),
              ),
            ),
          ),
        ],
      );
    } else {
      return buildLeft();
    }
  }

  Widget buildLeft() {
    return Material(
      child: Column(
        children: [
          SizedBox(height: MediaQuery.paddingOf(context).top),
          SizedBox(
            height: 56,
            child: Row(
              children: [
                const SizedBox(width: 8),
                Tooltip(
                  message: "Back".tl,
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back),
                    onPressed: context.pop,
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: Text(
                    "Settings".tl,
                    style: ts.s20,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          buildSearchField(),
          Expanded(
            child: _searchQuery.trim().isEmpty
                ? buildCategories()
                : buildSearchResults(),
          ),
        ],
      ),
    );
  }

  Widget buildSearchField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _searchQuery = v),
        decoration: InputDecoration(
          hintText: "Search settings".tl,
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchQuery.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _searchQuery = '';
                      _searchTarget = null;
                    });
                  },
                ),
        ),
      ),
    );
  }

  Widget buildSearchResults() {
    final results = _cachedSearchResults;
    if (results.isEmpty) {
      return Center(
        child: Text("No matching settings".tl, style: ts.s14),
      ).paddingTop(32);
    }
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: results.length,
      itemBuilder: (context, index) {
        final e = results[index];
        final localizedTitle = e.title.tl;
        final isAliasOnly =
            _cachedAliasMatchedTitles[e.category]?.contains(localizedTitle) ??
            false;
        return ListTile(
          key: ValueKey('settings-result-${e.title}'),
          leading: Icon(icons[e.category]),
          title: SettingsHighlightedText(
            text: localizedTitle,
            query: _searchQuery,
            highlightAll: isAliasOnly,
          ),
          subtitle: SettingsHighlightedText(
            text: categories[e.category].tl,
            query: _searchQuery,
          ),
          onTap: () => _openSettingsResult(e),
        );
      },
    );
  }

  void _openSettingsResult(SettingsSearchEntry entry) {
    late final SettingsSearchTarget target;
    target = SettingsSearchTarget(
      categoryIndex: entry.category,
      titleKey: entry.title,
      token: ++_searchJumpToken,
      onHandled: () {
        if (mounted && identical(_searchTarget, target)) {
          setState(() {
            _searchTarget = null;
          });
        }
      },
    );
    _scheduleTargetExpire(target, 4);
    if (enableTwoViews) {
      setState(() {
        currentPage = entry.category;
        _searchTarget = target;
      });
    } else {
      FocusManager.instance.primaryFocus?.unfocus();
      context.to(
        () => _SettingsDetailPage(
          pageIndex: entry.category,
          searchQuery: _searchQuery,
          searchTarget: target,
          aliasMatchedTitles: _cachedAliasMatchedTitles,
        ),
      );
    }
  }

  Widget buildCategories() {
    Widget buildItem(String name, int id) {
      final bool selected = id == currentPage;

      Widget content = AnimatedContainer(
        key: ValueKey(id),
        duration: const Duration(milliseconds: 200),
        width: double.infinity,
        height: 46,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
        decoration: BoxDecoration(
          color: selected ? colors.primaryContainer.toOpacity(0.36) : null,
          border: Border(
            left: BorderSide(
              color: selected ? colors.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          children: [
            Icon(icons[id]),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                name,
                style: ts.s16,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (selected) const Icon(Icons.arrow_right),
          ],
        ),
      );

      return Padding(
        padding: enableTwoViews
            ? const EdgeInsets.fromLTRB(8, 0, 8, 0)
            : EdgeInsets.zero,
        child: ClickInkWell(
          onTap: () {
            if (enableTwoViews) {
              setState(() => currentPage = id);
            } else {
              context.to(() => _SettingsDetailPage(pageIndex: id));
            }
          },
          child: content,
        ).paddingVertical(4),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: categories.length,
      itemBuilder: (context, index) => buildItem(categories[index].tl, index),
    );
  }

  Widget buildRight() {
    if (currentPage == -1) {
      return const SizedBox();
    }
    // ②b 内容列 840 居中：只在双栏右栏生效；手机档不走 buildRight，
    // 天然无效果。
    return Align(
      alignment: Alignment.center,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: contentColumnMaxWidth),
        child: Navigator(
          onGenerateRoute: (settings) {
            return PageRouteBuilder(
              pageBuilder: (context, animation, secondaryAnimation) {
                return _buildSettingsContent(currentPage);
              },
              transitionDuration: Duration.zero,
            );
          },
        ),
      ),
    );
  }

  Widget _buildSettingsContent(int pageIndex) {
    return SettingsCategoryScope(
      categoryIndex: pageIndex,
      child: _settingsCategoryPage(pageIndex),
    );
  }
}

Widget _settingsCategoryPage(int pageIndex) {
  return switch (pageIndex) {
    0 => const ExploreSettings(),
    1 => const ReaderSettings(),
    2 => const ReadingStatsPage(),
    3 => const AppearanceSettings(),
    4 => const LocalFavoritesSettings(),
    5 => const AppSettings(),
    6 => const NetworkSettings(),
    7 => const AboutSettings(),
    8 => const DebugPage(),
    _ => throw UnimplementedError(),
  };
}

class _SettingsDetailPage extends StatefulWidget {
  const _SettingsDetailPage({
    required this.pageIndex,
    this.searchQuery = '',
    this.searchTarget,
    this.aliasMatchedTitles = const {},
  });

  final int pageIndex;
  final String searchQuery;
  final SettingsSearchTarget? searchTarget;
  final Map<int, Set<String>> aliasMatchedTitles;

  @override
  State<_SettingsDetailPage> createState() => _SettingsDetailPageState();
}

class _SettingsDetailPageState extends State<_SettingsDetailPage> {
  SettingsSearchTarget? _target;

  @override
  void initState() {
    super.initState();
    _target = widget.searchTarget;
    final target = _target;
    if (target != null && !target.isHandled) {
      final previous = target.onHandled;
      target.onHandled = () {
        previous?.call();
        if (mounted && identical(_target, target)) {
          setState(() {
            _target = null;
          });
        }
      };
    }
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSearchScope(
      query: widget.searchQuery,
      target: _target,
      aliasMatchedTitles: widget.aliasMatchedTitles,
      child: SettingsCategoryScope(
        categoryIndex: widget.pageIndex,
        child: Material(child: _settingsCategoryPage(widget.pageIndex)),
      ),
    );
  }
}
