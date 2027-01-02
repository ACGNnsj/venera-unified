part of 'search_page.dart';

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
                                  ? SizedBox.square(
                                      dimension: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,

                                        value:
                                            MediaQuery.disableAnimationsOf(
                                              context,
                                            )
                                            ? 0.5
                                            : null,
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

  bool get _detailed =>
      GlobalPreferenceStore(appdata.settings)
          .read(DiscoveryPreferences.searchHistoryDetailedMode);

  bool get _showClear =>
      GlobalPreferenceStore(appdata.settings)
          .read(DiscoveryPreferences.showClearSearchHistoryButton);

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
