import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/side_bar.dart';
import 'package:venera_unified/components/window_frame.dart';
import 'package:venera_unified/components/window_selection_task.dart';
import 'package:venera_unified/features/comic_details/archive_download_dialog.dart';
import 'package:venera_unified/features/comic_collection/add_to_collection_dialog.dart';
import 'package:venera_unified/features/comic_collection/collection_source.dart';
import 'package:venera_unified/features/comic_collection/comic_collection_edit_page.dart';
import 'package:venera_unified/features/comic_collection/comic_collection_store.dart';
import 'package:venera_unified/features/comic_details/comments_page.dart';
import 'package:venera_unified/features/comic_details/favorite.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/favorites/favorites_api.dart';
import 'package:venera_unified/features/favorites/read_later.dart';
import 'package:venera_unified/features/history/history_api.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/features/local_comics/download.dart';
import 'package:venera_unified/features/reader/reader.dart';
import 'package:venera_unified/features/search/search_shortcut.dart';
import 'package:venera_unified/features/search/search_shortcuts.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/app_data_operations.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/file_interaction.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/navigation_admission.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/routing/page_jump_target.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/features/comic_details/rating_dialog.dart';

/// Where "continue reading" opens, or null when the saved chapter is gone.
///
/// Kept pure so the decision is testable without a BuildContext; the caller
/// owns the message and the navigation.
({int chapter, int page, int? group})? continueReadingTarget({
  required History? history,
  required ComicChapters? chapters,
}) {
  if (history == null || !history.hasReadingProgress) {
    return (
      chapter: history?.ep ?? 1,
      page: history?.page ?? 1,
      group: history?.group,
    );
  }
  if (chapters == null) {
    return (chapter: history.ep, page: history.page, group: history.group);
  }
  final chapter = history.resolveChapter(chapters);
  if (chapter == null) return null;
  // A resolved chapter is flattened, so the saved group must not reapply.
  return (chapter: chapter, page: history.page, group: null);
}

abstract mixin class ComicPageActions {
  void update();

  /// Re-runs the detail fetch. Needed after an edit that changes what the
  /// source will return (currently: editing the collection this comic is),
  /// where a plain [update] would rebuild from the stale data still in hand.
  void reloadDetails();

  BuildContext get context;

  MenuRouteController get contextMenus;

  bool isComicActive(ComicDetails value);

  ComicDetails get comic;

  ComicSource get comicSource => ComicSource.find(comic.sourceKey)!;

  /// Whether this page is showing a user-assembled collection rather than a
  /// comic from a real source. Gates the actions that assume an upstream source.
  bool get _isCollection =>
      ComicCollectionStore.isCollectionSourceKey(comic.sourceKey);

  History? get history;

  ComicDetails? _likingComic;

  bool get isLiking => _likingComic != null && isComicActive(_likingComic!);

  bool isLiked = false;

  Future<void> likeOrUnlike() async {
    if (isLiking) return;
    final target = comic;
    final wasLiked = isLiked;
    _likingComic = target;
    update();
    Res<bool> result;
    try {
      result = await comicSource.likeOrUnlikeComic!(target.id, wasLiked);
    } catch (error, stack) {
      result = Res.fromException(error, stack);
    } finally {
      if (identical(_likingComic, target)) _likingComic = null;
    }
    if (!isComicActive(target)) return;
    if (result.error) {
      final currentContext = context;
      if (currentContext.mounted) {
        currentContext.showMessage(message: result.errorMessage!);
      }
    } else {
      isLiked = !wasLiked;
    }
    update();
  }

  /// whether the comic is added to local favorite
  bool isAddToLocalFav = false;

  /// whether the comic is favorite on the server
  bool isFavorite = false;

  FavoriteItem _toFavoriteItem() {
    var tags = <String>[];
    for (var e in comic.tags.entries) {
      tags.addAll(e.value.map((tag) => '${e.key}:$tag'));
    }
    return FavoriteItem(
      id: comic.id,
      name: comic.title,
      coverPath: comic.cover,
      author: comic.subTitle ?? comic.uploader ?? '',
      type: comic.comicType,
      tags: tags,
    );
  }

  void openFavPanel() {
    final target = comic;
    final owner = context;
    showSideBar(
      appNavigation.rootContext,
      ComicFavoritePanel(
        cid: comic.id,
        type: comic.comicType,
        isFavorite: isFavorite,
        onFavorite: (local, network) {
          if (!owner.mounted || !isComicActive(target)) return;
          if (network != null) {
            isFavorite = network;
          }
          if (local != null) {
            isAddToLocalFav = local;
          }
          update();
        },
        favoriteItem: _toFavoriteItem(),
        updateTime: comic.findUpdateTime(),
      ),
    );
  }

  ComicDetails? _addingQuickFavorite;

  Future<void> quickFavorite() async {
    if (_addingQuickFavorite != null) return;
    var folder = GlobalPreferenceStore(
      appdata.settings,
    ).read(FavoritePreferences.quickFavorite);
    if (folder == null) {
      return;
    }
    final owner = context;
    final target = comic;
    final item = _toFavoriteItem();
    final updateTime = target.findUpdateTime();
    final manager = FavoritesScope.read(context);
    final generation = manager.connectionGeneration;
    _addingQuickFavorite = target;
    try {
      await AppDataOperations.instance.access(() async {
        if (!owner.mounted || !isComicActive(target)) return;
        if (manager.connectionGeneration != generation) {
          throw StateError('Favorites database changed. Try again.');
        }
        await manager.addComic(folder, item, null, updateTime);
      });
      if (!owner.mounted || !isComicActive(target)) return;
      isAddToLocalFav = true;
      update();
      owner.showMessage(
        message: 'Added to @folder'.tlParams({'folder': folder}),
      );
    } catch (error, stack) {
      Log.error('Quick favorite', error, stack);
      if (owner.mounted && isComicActive(target)) {
        owner.showMessage(message: error.toString());
      }
    } finally {
      if (identical(_addingQuickFavorite, target)) _addingQuickFavorite = null;
    }
  }

  Widget buildReadLaterAction() => ReadLaterButton(
    comic: _toFavoriteItem(),
    onChanged: () {
      isAddToLocalFav = FavoritesScope.read(
        context,
      ).isExist(comic.id, comic.comicType);
      update();
    },
  );

  Future<void>? _sharing;

  Future<void> share() {
    if (_sharing case final pending?) return pending;
    final owner = context;
    if (!NavigationAdmission.allows(owner)) return Future.value();
    final target = comic;
    final route = ModalRoute.of(owner);
    bool isCurrentOwner() =>
        owner.mounted &&
        isComicActive(target) &&
        route?.isCurrent != false &&
        identical(ModalRoute.of(owner), route);
    final text =
        '${target.title}${target.url == null ? '' : '\n${target.url}'}';
    final window = owner.getInheritedWidgetOfExactType<WindowFrameController>();
    final operation = () async {
      try {
        final result = await Share.shareText(
          text,
          resolveOrigin: () => owner.sharePositionOrigin,
          canShare: () =>
              isCurrentOwner() &&
              window?.isClosing != true &&
              NavigationAdmission.allows(owner),
        );
        if (result == ShareTextResult.copied &&
            owner.mounted &&
            isCurrentOwner() &&
            window?.isClosing != true) {
          owner.showMessage(message: 'Copied'.tl);
        }
      } catch (error, stack) {
        Log.error('Share', error, stack);
        if (owner.mounted && isCurrentOwner() && window?.isClosing != true) {
          owner.showMessage(message: 'Error'.tl);
        } else {
          Error.throwWithStackTrace(error, stack);
        }
      }
    }();
    _sharing = operation;
    // Queued requests check admission again before opening native UI. Once
    // dispatched, the window must join acknowledgment even after page removal.
    window?.trackExitTask(operation);
    unawaited(
      operation.then<void>(
        (_) {
          if (identical(_sharing, operation)) _sharing = null;
        },
        onError: (Object _, StackTrace _) {
          if (identical(_sharing, operation)) _sharing = null;
        },
      ),
    );
    return operation;
  }

  /// read the comic
  ///
  /// [ep] the episode number, start from 1
  ///
  /// [page] the page number, start from 1
  ///
  /// [group] the chapter group number, start from 1
  void read([int? ep, int? page, int? group]) {
    if (_openingReader) return;
    _openingReader = true;
    Future<void> opening;
    try {
      opening = openReader(ep, page, group);
    } catch (error) {
      _openingReader = false;
      rethrow;
    }
    opening.whenComplete(() => _openingReader = false).then((_) {
      onReadEnd();
    });
  }

  /// Pushes the reader route. Kept apart from [read] so the re-entry guard
  /// can be exercised without opening a real reader.
  Future<void> openReader(int? ep, int? page, int? group) async {
    await appNavigation.rootContext.to<void>(
      () => Reader(
        onClosed: ReaderSessionScope.onClosedOf(appNavigation.rootContext),
        type: comic.comicType,
        cid: comic.id,
        name: comic.title,
        chapters: comic.chapters,
        initialChapter: ep,
        initialPage: page,
        initialChapterGroup: group,
        history: history ?? History.fromModel(model: comic, ep: 0, page: 0),
        author: comic.findAuthor() ?? '',
        tags: comic.plainTags,
      ),
    );
  }

  /// Whether a reader opened from this page is still open.
  bool _openingReader = false;

  void continueRead() {
    final target = continueReadingTarget(
      history: latestHistory() ?? history,
      chapters: comic.chapters,
    );
    if (target == null) {
      // The saved chapter is gone. Keep the row and let the reader pick.
      context.showMessage(message: historyChapterUnavailableMessage.tl);
      return;
    }
    read(target.chapter, target.page, target.group);
  }

  /// The freshest progress for this comic. The detail page re-reads the shared
  /// history cache so a stale snapshot cannot send the reader back.
  History? latestHistory() => history;

  void onReadEnd();

  bool _choosingDownload = false;

  Future<void> download() async {
    if (_choosingDownload) return;
    final owner = context;
    if (!owner.mounted) return;
    final admission = WindowSelectionTask(owner);
    if (!admission.canPresent) return;
    final target = comic;
    final source = comicSource;
    final library = LocalManager();
    bool canContinue() => admission.canPresent && isComicActive(target);
    if (!canContinue()) return;
    _choosingDownload = true;
    try {
      if (library.isDownloading(target.id, target.comicType)) {
        owner.showMessage(message: "The comic is downloading".tl);
        return;
      }
      if (target.chapters == null &&
          library.isDownloaded(target.id, target.comicType, 0)) {
        owner.showMessage(message: "The comic is downloaded".tl);
        return;
      }

      if (source.archiveDownloader != null) {
        final selection = await showArchiveDownloadDialog(
          context: owner,
          downloader: source.archiveDownloader!,
          comicId: target.id,
        );
        if (!owner.mounted || !canContinue() || selection == null) {
          return;
        }
        if (selection.url != null) {
          if (library.isDownloading(target.id, target.comicType)) return;
          library.addTask(
            ArchiveDownloadTask(selection.url!, target, storage: library),
          );
          owner.showMessage(message: "Download started".tl);
          update();
          return;
        }
      }

      if (!owner.mounted || !canContinue()) return;
      if (library.isDownloading(target.id, target.comicType)) return;
      if (target.chapters == null) {
        library.addTask(
          ImagesDownloadTask(
            storage: library,
            source: source,
            comicId: target.id,
            comic: target,
          ),
        );
      } else {
        final chapterIds = List<String>.unmodifiable(target.chapters!.ids);
        final chapterTitles = List<String>.unmodifiable(
          target.chapters!.titles,
        );
        var downloaded = <int>[];
        var localComic = library.find(target.id, target.comicType);
        if (localComic != null) {
          for (int i = 0; i < chapterIds.length; i++) {
            if (localComic.downloadedChapters.contains(chapterIds[i]) &&
                !localComic.incompleteChapters.containsKey(chapterIds[i])) {
              downloaded.add(i);
            }
          }
        }
        final selected = await showSideBar<List<int>>(
          owner,
          _SelectDownloadChapter(
            chapterTitles,
            List<int>.unmodifiable(downloaded),
            isCurrent: () =>
                owner.mounted && admission.active && isComicActive(target),
          ),
        );
        if (!owner.mounted || !canContinue() || selected == null) {
          return;
        }
        if (library.isDownloading(target.id, target.comicType)) return;
        final pending = <String>[];
        var skipped = 0;
        for (final i in selected) {
          final chapterId = chapterIds[i];
          if (localComic != null &&
              localComic.downloadedChapters.contains(chapterId) &&
              !localComic.incompleteChapters.containsKey(chapterId)) {
            skipped++;
          } else {
            pending.add(chapterId);
          }
        }
        if (pending.isEmpty) {
          owner.showMessage(
            message: "Selected chapters are already downloaded".tl,
          );
          return;
        }
        library.addTask(
          ImagesDownloadTask(
            storage: library,
            source: source,
            comicId: target.id,
            comic: target,
            chapters: pending,
          ),
        );
        if (skipped > 0) {
          owner.showMessage(
            message: "Download started (@a new, @b skipped)".tlParams({
              'a': pending.length,
              'b': skipped,
            }),
          );
          update();
          return;
        }
      }
      owner.showMessage(message: "Download started".tl);
      update();
    } catch (error, stack) {
      Log.error('Download selection', error, stack);
      if (owner.mounted && canContinue()) {
        owner.showMessage(message: error.toString());
      }
    } finally {
      _choosingDownload = false;
    }
  }

  void onTapTag(String tag, String namespace) {
    var target = searchTargetForTag(tag, namespace);
    var context = appNavigation.mainNavigatorKey!.currentContext!;
    target?.jump(context);
  }

  PageJumpTarget? searchTargetForTag(String tag, String namespace) {
    return comicSource.handleClickTagEvent?.call(namespace, tag);
  }

  void onLongPressTag(String tag, String namespace, BuildContext tagContext) {
    final target = comic;
    final renderBox = tagContext.findRenderObject() as RenderBox;
    final offset = renderBox.localToGlobal(Offset.zero);
    final shortcut = searchTargetForTag(tag, namespace) == null
        ? null
        : SearchShortcut(
            kind: isAuthorNamespace(namespace)
                ? SearchShortcutKind.author
                : SearchShortcutKind.tag,
            sourceKey: comic.sourceKey,
            namespace: namespace,
            value: tag,
          );
    showSearchShortcutMenu(
      menus: contextMenus,
      isValid: () => isComicActive(target),
      context: tagContext,
      location: Offset(
        offset.dx + renderBox.size.width / 2 - 121,
        offset.dy + renderBox.size.height - 8,
      ),
      copyText: tag,
      shortcut: shortcut,
    );
  }

  void showMoreActions() {
    final target = comic;
    contextMenus.show(context, Offset(context.width - 16, context.padding.top), [
      MenuEntry(
        icon: Icons.copy,
        text: "Copy Title".tl,
        onClick: () {
          Clipboard.setData(ClipboardData(text: target.title));
          context.showMessage(message: "Copied".tl);
        },
      ),
      MenuEntry(
        icon: Icons.copy_rounded,
        text: "Copy ID".tl,
        onClick: () {
          Clipboard.setData(ClipboardData(text: target.id));
          context.showMessage(message: "Copied".tl);
        },
      ),
      // A collection offers its own editor here; anything else can be filed
      // into one. The two are mutually exclusive since collections cannot nest.
      if (_isCollection)
        MenuEntry(
          icon: Icons.library_books_outlined,
          text: 'Edit collection'.tl,
          onClick: () {
            final id = comic.id;
            // Main navigator, not the root one this menu is positioned
            // against: the editor pushes comic pages, and those must land
            // above it.
            final host =
                appNavigation.mainNavigatorKey?.currentContext ?? context;
            unawaited(
              host.to(() => ComicCollectionEditPage(collectionId: id)).then((
                _,
              ) async {
                // The editor writes straight to the store, so returning
                // is the signal to re-read: name, cover, layout and
                // member order all change what the source hands back.
                try {
                  refreshCollectionSources();
                } catch (error, stack) {
                  Log.error(
                    'Collection',
                    'Refresh after edit failed: $error',
                    stack,
                  );
                }
                reloadDetails();
              }),
            );
          },
        )
      else
        MenuEntry(
          icon: Icons.library_books_outlined,
          text: 'Add to collection'.tl,
          onClick: () {
            showAddToCollectionDialog(context, [
              Comic(
                comic.title,
                comic.cover,
                comic.id,
                comic.subTitle,
                comic.plainTags,
                comic.description ?? '',
                comic.sourceKey,
                comic.maxPage,
                null,
              ),
            ]);
          },
        ),
      if (target.url != null)
        MenuEntry(
          icon: Icons.link,
          text: "Copy URL".tl,
          onClick: () {
            Clipboard.setData(ClipboardData(text: target.url!));
            context.showMessage(message: "Copied".tl);
          },
        ),
      if (target.url != null)
        MenuEntry(
          icon: Icons.open_in_browser,
          text: "Open in Browser".tl,
          onClick: () {
            launchUrlString(target.url!);
          },
        ),
    ], isValid: () => isComicActive(target));
  }

  void showComments() {
    showSideBar(
      appNavigation.rootContext,
      CommentsPage(data: comic, source: comicSource),
    );
  }

  void starRating() {
    final source = comicSource;
    if (!source.isLogged) return;
    final id = comic.id;
    showDialog<void>(
      context: context,
      builder: (_) => ComicRatingDialog(
        submit: (rating) => source.starRatingFunc!(id, rating),
      ),
    );
  }
}

/// Chapter indices covered by a 1-based inclusive chapter number range.
///
/// The range is clamped to the available chapters and already downloaded
/// chapters are skipped, so only downloadable chapters remain.
List<int> chapterRangeIndices({
  required int start,
  required int end,
  required int chapterCount,
  required Iterable<int> downloaded,
}) {
  final from = start <= end ? start : end;
  final to = start <= end ? end : start;
  final first = from < 1 ? 1 : from;
  final last = to > chapterCount ? chapterCount : to;
  if (first > last) return const [];
  final skip = downloaded.toSet();
  return [
    for (var index = first - 1; index < last; index++)
      if (!skip.contains(index)) index,
  ];
}

class _SelectDownloadChapter extends StatefulWidget {
  const _SelectDownloadChapter(
    this.eps,
    this.downloadedEps, {
    required this.isCurrent,
  });

  final List<String> eps;
  final List<int> downloadedEps;
  final bool Function() isCurrent;

  @override
  State<_SelectDownloadChapter> createState() => _SelectDownloadChapterState();
}

class _SelectDownloadChapterState extends State<_SelectDownloadChapter> {
  List<int> selected = [];
  WindowSelectionTask? _owner;
  NavigatorState? _navigator;
  Object _generation = Object();
  bool _confirming = false;
  final TextEditingController _startController = TextEditingController();
  final TextEditingController _endController = TextEditingController();

  @override
  void dispose() {
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A surviving sidebar never adopts a replacement application or window.
    _owner ??= WindowSelectionTask(context);
    _navigator ??= Navigator.of(context);
  }

  @override
  void didUpdateWidget(covariant _SelectDownloadChapter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.eps != widget.eps ||
        oldWidget.downloadedEps != widget.downloadedEps ||
        oldWidget.isCurrent != widget.isCurrent) {
      _generation = Object();
      selected = [];
    }
  }

  bool _canSelect(Object generation) =>
      mounted &&
      identical(generation, _generation) &&
      !_confirming &&
      _owner?.canPresent == true &&
      Navigator.maybeOf(context) == _navigator &&
      widget.isCurrent();

  void _submit(Object generation, List<int> selection) {
    if (!_canSelect(generation)) return;
    _confirming = true;
    try {
      _navigator!.pop<List<int>>(List<int>.unmodifiable(selection));
    } finally {
      _confirming = false;
    }
  }

  void _submitRange(Object generation, int chapterCount, List<int> downloaded) {
    final start = int.tryParse(_startController.text.trim()) ?? 1;
    final end = int.tryParse(_endController.text.trim()) ?? chapterCount;
    final selection = chapterRangeIndices(
      start: start,
      end: end,
      chapterCount: chapterCount,
      downloaded: downloaded,
    );
    if (selection.isEmpty) return;
    _submit(generation, selection);
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    final active = _canSelect(generation);
    final eps = widget.eps;
    final downloaded = widget.downloadedEps;
    return Scaffold(
      appBar: Appbar(
        title: Text("Download".tl),
        backgroundColor: context.colorScheme.surfaceContainerLow,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: eps.length,
              itemBuilder: (context, i) {
                return CheckboxListTile(
                  title: Text(eps[i]),
                  value: selected.contains(i) || downloaded.contains(i),
                  onChanged: !active || downloaded.contains(i)
                      ? null
                      : (v) {
                          if (!_canSelect(generation)) return;
                          setState(() {
                            if (selected.contains(i)) {
                              selected.remove(i);
                            } else {
                              selected.add(i);
                            }
                          });
                        },
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('chapter-range-start'),
                    controller: _startController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: "Start".tl,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const ValueKey('chapter-range-end'),
                    controller: _endController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: "End".tl,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: !active
                      ? null
                      : () => _submitRange(generation, eps.length, downloaded),
                  child: Text("Select".tl),
                ),
              ],
            ),
          ),
          Container(
            height: 50,
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: TextButton(
                    onPressed: !active
                        ? null
                        : () {
                            final res = <int>[];
                            for (int i = 0; i < eps.length; i++) {
                              if (!downloaded.contains(i)) res.add(i);
                            }
                            _submit(generation, res);
                          },
                    child: Text("Download All".tl),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: FilledButton(
                    onPressed: !active || selected.isEmpty
                        ? null
                        : () {
                            if (selected.isEmpty) return;
                            _submit(generation, selected);
                          },
                    child: Text("Download Selected".tl),
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
          ),
          SizedBox(height: MediaQuery.of(context).padding.bottom),
        ],
      ),
    );
  }
}
