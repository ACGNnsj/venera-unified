import 'dart:async';

import 'package:venera_unified/features/history/history_scope.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/components/select.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/image_favorites/image_favorites_batch_download.dart';
import 'package:venera_unified/features/image_favorites/image_favorites_item.dart';
import 'package:venera_unified/features/image_favorites/type.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/extensions.dart';
import 'package:venera_unified/foundation/file_interaction.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

class ImageFavoritesPage extends StatefulWidget {
  const ImageFavoritesPage({this.manager, super.key, this.initialKeyword});

  final String? initialKeyword;

  final ImageFavoriteManager? manager;

  @override
  State<ImageFavoritesPage> createState() => _ImageFavoritesPageState();
}

class _ImageFavoritesPageState extends State<ImageFavoritesPage> {
  late ImageFavoriteManager _manager =
      widget.manager ?? HistoryScope.readImages(context);

  late ImageFavoriteSortType sortType;
  late TimeRange timeFilterSelect;
  late int numFilterSelect;

  // 所有的图片收藏
  List<ImageFavoritesComic> comics = [];

  late var controller = TextEditingController(
    text: widget.initialKeyword ?? "",
  );

  String get keyword => controller.text;

  // 进入关键词搜索模式
  bool searchMode = false;

  bool multiSelectMode = false;

  // 多选的时候选中的图片
  Map<ImageFavorite, bool> selectedImageFavorites = {};

  void update() {
    if (mounted) {
      setState(() {});
    }
  }

  int _refreshGeneration = 0;
  bool _loading = false;
  bool _deleting = false;
  bool _downloading = false;
  Object? _loadError;
  List<ImageFavoritesComic> _loadedComics = [];

  Future<void> updateImageFavorites() async {
    final generation = ++_refreshGeneration;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final result = await _manager.getAll(searchMode ? keyword : null);
      if (!mounted || generation != _refreshGeneration) return;
      setState(() {
        _loadedComics = result;
        _loading = false;
        sortImageFavorites();
        // Stored favorites may have moved; the old selection no longer applies.
        multiSelectMode = false;
        selectedImageFavorites.clear();
      });
    } catch (error, stack) {
      Log.error('Image Favorites', error, stack);
      if (!mounted || generation != _refreshGeneration) return;
      setState(() {
        _loading = false;
        _loadError = error;
      });
    }
  }

  Future<void> deleteSelected() async {
    if (_deleting || selectedImageFavorites.isEmpty) return;
    final owner = _manager;
    bool current() => mounted && identical(owner, _manager);
    setState(() => _deleting = true);
    try {
      final missed = await owner.deleteImageFavorite(
        selectedImageFavorites.keys,
      );
      if (!current()) return;
      setState(() {
        multiSelectMode = false;
        selectedImageFavorites.clear();
      });
      if (missed > 0 && mounted) {
        // Some selections no longer matched a saved chapter.
        context.showMessage(message: 'Error'.tl);
      }
    } catch (error, stack) {
      Log.error('Image Favorites', error, stack);
      if (mounted && identical(owner, _manager)) {
        context.showMessage(message: 'Error'.tl);
      }
    } finally {
      if (current()) setState(() => _deleting = false);
    }
  }

  void sortImageFavorites() {
    comics = List.of(_loadedComics);
    // 筛选到最终列表
    comics = comics.where((ele) {
      bool isFilter = true;
      if (timeFilterSelect != TimeRange.all) {
        isFilter = timeFilterSelect.contains(ele.time);
      }
      if (numFilterSelect != numFilterList[0]) {
        isFilter = ele.images.length > numFilterSelect;
      }
      return isFilter;
    }).toList();
    // 给列表排序
    switch (sortType) {
      case ImageFavoriteSortType.title:
        comics.sort((a, b) => a.title.compareTo(b.title));
      case ImageFavoriteSortType.timeAsc:
        comics.sort((a, b) => a.time.compareTo(b.time));
      case ImageFavoriteSortType.timeDesc:
        comics.sort((a, b) => b.time.compareTo(a.time));
      case ImageFavoriteSortType.maxFavorites:
        comics.sort((a, b) => b.images.length.compareTo(a.images.length));
      case ImageFavoriteSortType.favoritesCompareComicPages:
        comics.sort((a, b) {
          double tempA = a.images.length / a.maxPageFromEp;
          double tempB = b.images.length / b.maxPageFromEp;
          return tempB.compareTo(tempA);
        });
    }
  }

  @override
  void initState() {
    if (widget.initialKeyword != null) {
      searchMode = true;
    }
    sortType =
        ImageFavoriteSortType.values.firstWhereOrNull(
          (e) => e.value == appdata.implicitData["image_favorites_sort"],
        ) ??
        ImageFavoriteSortType.title;
    timeFilterSelect = TimeRange.fromString(
      appdata.implicitData["image_favorites_time_filter"],
    );
    numFilterSelect =
        appdata.implicitData["image_favorites_number_filter"] ??
        numFilterList[0];
    updateImageFavorites();
    _manager.addListener(updateImageFavorites);
    super.initState();
  }

  @override
  void didUpdateWidget(ImageFavoritesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.manager ?? HistoryScope.readImages(context);
    if (identical(next, _manager)) return;
    _manager.removeListener(updateImageFavorites);
    _manager = next;
    _deleting = false;
    multiSelectMode = false;
    selectedImageFavorites.clear();
    _loadedComics = [];
    comics = [];
    _manager.addListener(updateImageFavorites);
    updateImageFavorites();
  }

  @override
  void dispose() {
    _manager.removeListener(updateImageFavorites);
    scrollController.dispose();
    controller.dispose();
    super.dispose();
  }

  Future<void> downloadSelected() async {
    if (_downloading || _deleting || selectedImageFavorites.isEmpty) return;
    final entries = planImageFavoritesDownload(
      comics: comics,
      selected: selectedImageFavorites,
    );
    if (entries.isEmpty) return;
    final selection = await DirectoryPicker().pickDirectory();
    if (selection == null) return;
    if (!mounted) {
      await selection.dispose();
      return;
    }
    final owner = _manager;
    bool current() => mounted && identical(owner, _manager);
    var cancelled = false;
    final cancelSignal = Completer<void>();
    void cancel() {
      cancelled = true;
      if (!cancelSignal.isCompleted) {
        cancelSignal.complete();
      }
    }

    final controller = showLoadingDialog(
      context,
      message: 'Saving images... @a/@b'.tlParams({'a': 0, 'b': entries.length}),
      onCancel: cancel,
    );
    setState(() => _downloading = true);
    try {
      await selection.retainAccessForSession();
      if (!current()) return;
      final result = await selection.withDirectory((directory) async {
        if (!current()) return const ImageFavoritesDownloadResult();
        return writeImageFavorites(
          directory: directory,
          entries: entries,
          read: (image, stop, signal) =>
              ImageFavoritesProvider(image)
                  .readBytes(checkStop: stop, cancelSignal: signal),
          checkStop: () {
            if (cancelled) throw const ImageFavoritesDownloadCancelled();
          },
          cancelSignal: cancelSignal.future,
          isCancelled: () => cancelled,
          onProgress: (done, total) => controller.setMessage(
            'Saving images... @a/@b'.tlParams({'a': done, 'b': total}),
          ),
        );
      });
      controller.close();
      if (cancelled) return;
      if (!mounted) return;
      if (!identical(owner, _manager)) return;
      context.showMessage(
        message: 'Saved @a images, skipped @b, failed @c'.tlParams({
          'a': result.saved,
          'b': result.skipped,
          'c': result.failed,
        }),
      );
    } catch (error, stack) {
      controller.close();
      if (cancelled) return;
      Log.error('Image Favorites', error, stack);
      if (!mounted) return;
      if (!identical(owner, _manager)) return;
      context.showMessage(message: 'Error'.tl);
    } finally {
      controller.close();
      if (current()) {
        setState(() => _downloading = false);
      } else {
        _downloading = false;
      }
      await selection.dispose();
    }
  }

  Widget buildMultiSelectMenu() {
    return MenuButton(
      entries: [
        MenuEntry(
          icon: Icons.download_outlined,
          text: "Download".tl,
          onClick: downloadSelected,
        ),
        MenuEntry(
          icon: Icons.delete_outline,
          text: "Delete".tl,
          onClick: deleteSelected,
        ),
      ],
    );
  }

  var scrollController = ScrollController();

  void selectAll() {
    for (var c in comics) {
      for (var i in c.images) {
        selectedImageFavorites[i] = true;
      }
    }
    update();
  }

  void deSelect() {
    setState(() {
      selectedImageFavorites.clear();
    });
  }

  void addSelected(ImageFavorite i) {
    if (selectedImageFavorites[i] == null) {
      selectedImageFavorites[i] = true;
    } else {
      selectedImageFavorites.remove(i);
    }
    if (selectedImageFavorites.isEmpty) {
      multiSelectMode = false;
    } else {
      multiSelectMode = true;
    }
    update();
  }

  @override
  Widget build(BuildContext context) {
    List<Widget> selectActions = [
      IconButton(
        icon: const Icon(Icons.select_all),
        tooltip: "Select All".tl,
        onPressed: selectAll,
      ),
      IconButton(
        icon: const Icon(Icons.deselect),
        tooltip: "Deselect".tl,
        onPressed: deSelect,
      ),
      buildMultiSelectMenu(),
    ];

    var scrollWidget = SmoothCustomScrollView(
      controller: scrollController,
      slivers: [
        if (!searchMode && !multiSelectMode)
          SliverAppbar(
            title: Text("Image Favorites".tl),
            actions: [
              Tooltip(
                message: "Search".tl,
                child: IconButton(
                  icon: const Icon(Icons.search),
                  onPressed: () {
                    setState(() {
                      searchMode = true;
                    });
                  },
                ),
              ),
              Tooltip(
                message: "Sort".tl,
                child: IconButton(
                  isSelected:
                      timeFilterSelect != TimeRange.all ||
                      numFilterSelect != numFilterList[0],
                  icon: const Icon(Icons.sort_rounded),
                  onPressed: sort,
                ),
              ),
              Tooltip(
                message: multiSelectMode
                    ? "Exit Multi-Select".tl
                    : "Multi-Select".tl,
                child: IconButton(
                  icon: const Icon(Icons.checklist),
                  onPressed: () {
                    setState(() {
                      multiSelectMode = !multiSelectMode;
                    });
                  },
                ),
              ),
            ],
          )
        else if (multiSelectMode)
          SliverAppbar(
            leading: Tooltip(
              message: "Cancel".tl,
              child: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  setState(() {
                    multiSelectMode = false;
                    selectedImageFavorites.clear();
                  });
                },
              ),
            ),
            title: Text(selectedImageFavorites.length.toString()),
            actions: selectActions,
          )
        else if (searchMode)
          SliverAppbar(
            leading: Tooltip(
              message: "Cancel".tl,
              child: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () {
                  controller.clear();
                  setState(() {
                    searchMode = false;
                    controller.clear();
                    updateImageFavorites();
                  });
                },
              ),
            ),
            title: TextField(
              autofocus: true,
              controller: controller,
              decoration: InputDecoration(
                hintText: "Search".tl,
                border: InputBorder.none,
              ),
              onChanged: (v) {
                updateImageFavorites();
              },
            ),
          ),
        if (_loading || _deleting)
          SliverToBoxAdapter(
            child: LinearProgressIndicator(
              value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
            ),
          ),
        if (_loadError != null)
          SliverToBoxAdapter(
            child: TextButton.icon(
              onPressed: updateImageFavorites,
              icon: const Icon(Icons.refresh),
              label: Text('Retry'.tl),
            ),
          ),
        SliverList(
          delegate: SliverChildBuilderDelegate((context, index) {
            return ImageFavoritesItem(
              manager: _manager,
              imageFavoritesComic: comics[index],
              selectedImageFavorites: selectedImageFavorites,
              addSelected: addSelected,
              multiSelectMode: multiSelectMode,
            );
          }, childCount: comics.length),
        ),
        SliverPadding(padding: EdgeInsets.only(top: context.padding.bottom)),
      ],
    );
    Widget body = Scrollbar(
      controller: scrollController,
      thickness: App.isDesktop ? 8 : 12,
      radius: const Radius.circular(8),
      interactive: true,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: context.width > changePoint
            ? scrollWidget.paddingHorizontal(8)
            : scrollWidget,
      ),
    );
    return PopScope(
      canPop: !multiSelectMode && !searchMode,
      onPopInvokedWithResult: (didPop, result) {
        if (multiSelectMode) {
          setState(() {
            multiSelectMode = false;
            selectedImageFavorites.clear();
          });
        } else if (searchMode) {
          controller.clear();
          searchMode = false;
          updateImageFavorites();
        }
      },
      child: body,
    );
  }

  void sort() {
    showDialog(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) {
        return _ImageFavoritesDialog(
          initSortType: sortType,
          initTimeFilterSelect: timeFilterSelect,
          initNumFilterSelect: numFilterSelect,
          updateConfig: (sortType, timeFilter, numFilter) {
            if (!mounted) return;
            setState(() {
              this.sortType = sortType;
              timeFilterSelect = timeFilter;
              numFilterSelect = numFilter;
              sortImageFavorites();
            });
          },
        );
      },
    );
  }
}

class _ImageFavoritesDialog extends StatefulWidget {
  const _ImageFavoritesDialog({
    required this.initSortType,
    required this.initTimeFilterSelect,
    required this.initNumFilterSelect,
    required this.updateConfig,
  });

  final ImageFavoriteSortType initSortType;
  final TimeRange initTimeFilterSelect;
  final int initNumFilterSelect;
  final Function updateConfig;

  @override
  State<_ImageFavoritesDialog> createState() => _ImageFavoritesDialogState();
}

class _ImageFavoritesDialogState extends State<_ImageFavoritesDialog> {
  List<String> optionTypes = ['Sort', 'Filter'];
  late var sortType = widget.initSortType;
  late var numFilter = widget.initNumFilterSelect;
  late TimeRangeType timeRangeType;
  DateTime? start;
  DateTime? end;
  TimeRange? _unchangedRollingRange;

  TimeRange? get _selectedTimeRange {
    if (timeRangeType == TimeRangeType.custom) {
      if (_unchangedRollingRange != null) return _unchangedRollingRange;
      final first = start, last = end;
      if (first == null || last == null || first.isAfter(last)) return null;
      return TimeRange(end: last, duration: last.difference(first));
    }
    return switch (timeRangeType) {
      TimeRangeType.all => TimeRange.all,
      TimeRangeType.lastWeek => TimeRange.lastWeek,
      TimeRangeType.lastMonth => TimeRange.lastMonth,
      TimeRangeType.lastHalfYear => TimeRange.lastHalfYear,
      TimeRangeType.lastYear => TimeRange.lastYear,
      TimeRangeType.custom => null,
    };
  }

  @override
  void initState() {
    super.initState();
    timeRangeType = switch (widget.initTimeFilterSelect) {
      TimeRange.all => TimeRangeType.all,
      TimeRange.lastWeek => TimeRangeType.lastWeek,
      TimeRange.lastMonth => TimeRangeType.lastMonth,
      TimeRange.lastHalfYear => TimeRangeType.lastHalfYear,
      TimeRange.lastYear => TimeRangeType.lastYear,
      _ => TimeRangeType.custom,
    };
    if (timeRangeType == TimeRangeType.custom) {
      final initial = widget.initTimeFilterSelect;
      // Non-preset rolling ranges remain rolling until a date is edited.
      if (initial.end == null) _unchangedRollingRange = initial;
      end = initial.end ?? DateTime.now();
      start = end!.subtract(widget.initTimeFilterSelect.duration);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selectedRange = _selectedTimeRange;
    Widget tabBar = Material(
      borderRadius: BorderRadius.circular(8),
      child: AppTabBar(
        key: PageStorageKey(optionTypes),
        tabs: optionTypes.map((e) => Tab(text: e.tl, key: Key(e))).toList(),
      ),
    ).paddingTop(context.padding.top);
    return ContentDialog(
      content: DefaultTabController(
        length: 2,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            tabBar,
            TabViewBody(
              children: [
                RadioGroup<ImageFavoriteSortType>(
                  groupValue: sortType,
                  onChanged: (v) {
                    setState(() {
                      sortType = v ?? sortType;
                    });
                  },
                  child: Column(
                    children: ImageFavoriteSortType.values
                        .map(
                          (e) => RadioListTile<ImageFavoriteSortType>(
                            title: Text(e.value.tl),
                            value: e,
                          ),
                        )
                        .toList(),
                  ),
                ),
                Column(
                  children: [
                    ListTile(
                      title: Text("Time Filter".tl),
                      trailing: Select(
                        current: timeRangeType.value.tl,
                        values: TimeRangeType.values
                            .map((e) => e.value.tl)
                            .toList(),
                        minWidth: 64,
                        onTap: (index) {
                          setState(() {
                            timeRangeType = TimeRangeType.values[index];
                          });
                        },
                      ),
                    ),
                    if (timeRangeType == TimeRangeType.custom)
                      Column(
                        children: [
                          ListTile(
                            title: Text("Start Time".tl),
                            trailing: TextButton(
                              onPressed: () async {
                                final last = end ?? DateTime.now();
                                final initial = start ?? last;
                                final minimum = DateTime(2000);
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate: initial,
                                  firstDate: initial.isBefore(minimum)
                                      ? initial
                                      : minimum,
                                  lastDate: last,
                                );
                                if (date != null &&
                                    mounted &&
                                    timeRangeType == TimeRangeType.custom) {
                                  setState(() {
                                    _unchangedRollingRange = null;
                                    start = date;
                                  });
                                }
                              },
                              child: Text(
                                start == null
                                    ? "Select Date".tl
                                    : DateFormat("yyyy-MM-dd").format(start!),
                              ),
                            ),
                          ),
                          ListTile(
                            title: Text("End Time".tl),
                            trailing: TextButton(
                              onPressed: () async {
                                final initial = end ?? start ?? DateTime.now();
                                final minimum = start ?? DateTime(2000);
                                final today = DateTime.now();
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate: initial,
                                  firstDate: initial.isBefore(minimum)
                                      ? initial
                                      : minimum,
                                  lastDate: initial.isAfter(today)
                                      ? initial
                                      : today,
                                );
                                if (date != null &&
                                    mounted &&
                                    timeRangeType == TimeRangeType.custom) {
                                  setState(() {
                                    _unchangedRollingRange = null;
                                    end = date;
                                  });
                                }
                              },
                              child: Text(
                                end == null
                                    ? "Select Date".tl
                                    : DateFormat("yyyy-MM-dd").format(end!),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ListTile(
                      title: Text("Image Favorites Greater Than".tl),
                      trailing: Select(
                        current: numFilter.toString(),
                        values: numFilterList.map((e) => e.toString()).toList(),
                        minWidth: 64,
                        onTap: (index) {
                          setState(() {
                            numFilter = numFilterList[index];
                          });
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          onPressed: selectedRange == null
              ? null
              : () {
                  appdata.implicitData["image_favorites_sort"] = sortType.value;
                  final timeRange = selectedRange;
                  appdata.implicitData["image_favorites_time_filter"] =
                      timeRange.toString();
                  appdata.implicitData["image_favorites_number_filter"] =
                      numFilter;
                  appdata.writeImplicitData();
                  if (mounted) {
                    Navigator.pop(context);
                    widget.updateConfig(sortType, timeRange, numFilter);
                  }
                },
          child: Text("Confirm".tl),
        ),
      ],
    );
  }
}
