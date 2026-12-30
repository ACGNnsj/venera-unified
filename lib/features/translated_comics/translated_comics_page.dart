import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart';
import 'package:venera_unified/features/favorites/favorites_manager.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/features/history/history_scope.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/features/reader/pre_translation_tasks.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_translation/translation_service.dart';
import 'package:venera_unified/foundation/image_translation/translation_store.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/routing/comic_navigation.dart' as comic_nav;

typedef _ComicMetadata = ({String title, String cover});

class _TranslationComicEntry {
  const _TranslationComicEntry({
    required this.sourceKey,
    required this.comicId,
    required this.title,
    required this.cover,
    this.translated,
  });

  final String sourceKey;
  final String comicId;
  final String title;
  final String cover;
  final StoredTranslationComic? translated;
}

class TranslatedComicsPage extends StatefulWidget {
  const TranslatedComicsPage({super.key});

  @override
  State<TranslatedComicsPage> createState() => _TranslatedComicsPageState();
}

class _TranslatedComicsPageState extends State<TranslatedComicsPage>
    with SingleTickerProviderStateMixin {
  var _keyword = '';
  final _searchController = TextEditingController();
  late final TabController _tabController;
  Listenable? _sources;
  List<_TranslationComicEntry>? _entries;

  bool get _showTranslated => _tabController.index == 0;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Listenable.merge([
      TranslationStore(),
      ImageTranslationService.instance,
      HistoryScope.read(context),
      FavoritesScope.read(context),
      LocalManager(),
    ]);
    if (_sources != null) {
      _sources!.removeListener(_reload);
    }
    _sources = next..addListener(_reload);
  }

  @override
  void dispose() {
    _sources?.removeListener(_reload);
    _tabController
      ..removeListener(_onTabChanged)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _reload() {
    _entries = null;
    if (mounted) setState(() {});
  }

  void _onTabChanged() {
    if (!_tabController.indexIsChanging) _reload();
  }

  String _key(String sourceKey, String comicId) => '$sourceKey\u0000$comicId';

  Map<String, _ComicMetadata> _knownMetadata() {
    final result = <String, _ComicMetadata>{};
    void add(String sourceKey, String comicId, String title, String cover) {
      final key = _key(sourceKey, comicId);
      final old = result[key];
      result[key] = (
        title: title.isNotEmpty ? title : old?.title ?? '',
        cover: cover.isNotEmpty ? cover : old?.cover ?? '',
      );
    }

    final historyManager = HistoryScope.read(context);
    if (historyManager.isInitialized) {
      for (final history in historyManager.getAll()) {
        add(history.sourceKey, history.id, history.title, history.cover);
      }
    }

    final favorites = FavoritesScope.read(context);
    try {
      for (final item in favorites.getReadLaterComics()) {
        add(item.sourceKey, item.id, item.title, item.cover);
      }
    } catch (_) {
      // Ignore if favorites database is not yet initialized.
    }

    try {
      for (final comic in LocalManager().getComics(LocalSortType.name)) {
        add(comic.sourceKey, comic.id, comic.title, comic.cover);
      }
    } catch (_) {
      // Ignore if local comics database is not yet initialized.
    }

    return result;
  }

  /// Restores display metadata for unread/not-translated library entries from
  /// matching local records (history including retained progress, and local
  /// favorites) without un-hiding history rows or triggering network fetches.
  _ComicMetadata _untranslatedMetadata(
    String sourceKey,
    String comicId,
    _ComicMetadata? known,
  ) {
    var title = known?.title.trim() ?? '';
    var cover = known?.cover.trim() ?? '';
    bool missing() => title.isEmpty || cover.isEmpty;
    void fill(String? name, String? image) {
      if (title.isEmpty) title = name?.trim() ?? '';
      if (cover.isEmpty) cover = image?.trim() ?? '';
    }

    if (!missing()) return (title: title, cover: cover);

    final type = ComicType.fromKey(sourceKey);
    final historyManager = HistoryScope.read(context);
    if (historyManager.isInitialized) {
      final history = historyManager.find(comicId, type);
      if (history != null && history.sourceKey == sourceKey) {
        fill(history.title, history.cover);
      }
    }

    if (missing()) {
      final favorites = FavoritesScope.read(context);
      try {
        if (favorites.isExist(comicId, type)) {
          for (final folder in favorites.find(comicId, type)) {
            final item = favorites.getComic(folder, comicId, type);
            if (item.sourceKey == sourceKey) {
              fill(item.title, item.cover);
              if (!missing()) break;
            }
          }
        }
      } catch (_) {
        // A damaged or uninitialized favorite must not hide other entries.
      }
    }

    return (title: title, cover: cover);
  }

  List<_TranslationComicEntry> _loadEntries() {
    final stored = ImageTranslationService.translatedComics;
    final byKey = <String, _TranslationComicEntry>{};
    final metadata = _knownMetadata();

    for (final item in stored) {
      final key = _key(item.sourceKey, item.comicId);
      final known = metadata[key];
      byKey[key] = _TranslationComicEntry(
        sourceKey: item.sourceKey,
        comicId: item.comicId,
        title: item.title.isNotEmpty ? item.title : known?.title ?? '',
        cover: item.cover.isNotEmpty ? item.cover : known?.cover ?? '',
        translated: item,
      );
    }

    if (!_showTranslated) {
      for (final rawKey in ImageTranslationService.enabledComicKeys) {
        final separator = rawKey.lastIndexOf('@');
        if (separator <= 0 || separator == rawKey.length - 1) continue;
        final comicId = rawKey.substring(0, separator);
        final sourceKey = rawKey.substring(separator + 1);
        final key = _key(sourceKey, comicId);
        if (byKey.containsKey(key)) continue;
        final known = _untranslatedMetadata(sourceKey, comicId, metadata[key]);
        byKey[key] = _TranslationComicEntry(
          sourceKey: sourceKey,
          comicId: comicId,
          title: known.title,
          cover: known.cover,
        );
      }
    }

    return byKey.values
        .where((item) => (item.translated != null) == _showTranslated)
        .toList();
  }

  List<_TranslationComicEntry> get _allItems {
    final entries = _entries ??= _loadEntries();
    final query = _keyword.trim().toLowerCase();
    return entries.where((item) {
      if (query.isEmpty) return true;
      final source = ComicSource.find(item.sourceKey)?.name ?? item.sourceKey;
      return item.title.toLowerCase().contains(query) ||
          item.comicId.toLowerCase().contains(query) ||
          source.toLowerCase().contains(query);
    }).toList()..sort((a, b) {
      final aTime =
          a.translated?.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime =
          b.translated?.updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });
  }

  Comic _asComic(_TranslationComicEntry item) {
    final title = item.title.isEmpty ? item.comicId : item.title;
    return Comic(
      title,
      item.cover,
      item.comicId,
      ComicSource.find(item.sourceKey)?.name,
      const [],
      '',
      item.sourceKey,
      null,
      null,
    );
  }

  Future<void> _openDetails(_TranslationComicEntry item) async {
    await comic_nav.openComicPage(
      context,
      id: item.comicId,
      sourceKey: item.sourceKey,
      cover: item.cover.isEmpty ? null : item.cover,
      title: item.title.isEmpty ? null : item.title,
    );
    if (mounted) _reload();
  }

  void _delete(StoredTranslationComic comic) {
    showConfirmDialog(
      context: context,
      title: 'Delete these translations for this comic?'.tl,
      content: 'This clears translations for the selected languages and text scope, keeps the glossary, and lets you translate again.'
          .tl,
      btnColor: context.colorScheme.error,
      onConfirm: () async {
        final manager = PreTranslationTaskManager.instance;
        final comicKey = '${comic.comicId}@${comic.sourceKey}';
        for (final task in manager.currentTasks.toList()) {
          if (task.comicKey == comicKey) {
            manager.cancel(task.id);
          }
        }
        await ImageTranslationService.instance.retranslate(
          comic.comicId,
          comic.sourceKey,
          clearGlossary: false,
        );
        manager.resetComicStatus(comic.comicId, comic.sourceKey);
        if (mounted) {
          _reload();
          context.showMessage(message: 'Translation results cleared'.tl);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _allItems;
    final comics = items.map(_asComic).toList();
    return Scaffold(
      body: SmoothCustomScrollView(
        slivers: [
          SliverAppbar(title: Text('Translation Library'.tl)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                controller: _searchController,
                onChanged: (value) => setState(() => _keyword = value),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _keyword.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _keyword = '');
                          },
                        ),
                  hintText: 'Search'.tl,
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(24)),
                  ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Material(
              child: AppTabBar(
                controller: _tabController,
                tabs: [
                  Tab(text: 'Translated'.tl),
                  Tab(text: 'Not translated'.tl),
                ],
              ),
            ),
          ),
          if (comics.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Text(
                  ImageTranslationService.translatedComics.isEmpty &&
                          ImageTranslationService.enabledComicKeys.isEmpty
                      ? 'No translation entries'.tl
                      : 'No matching items'.tl,
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
            )
          else
            SliverGridComics(
              comics: comics,
              keywordScope: ComicKeywordScope.personal,
              showHiddenCount: false,
              badgeBuilder: (comic) {
                final item = items.firstWhere(
                  (entry) =>
                      entry.comicId == comic.id &&
                      entry.sourceKey == comic.sourceKey,
                );
                return item.translated == null
                    ? 'Not translated'.tl
                    : '@count chapters'.tlParams({
                        'count': item.translated!.chapterCount,
                      });
              },
              onTap: (comic, _) {
                final item = items.firstWhere(
                  (entry) =>
                      entry.comicId == comic.id &&
                      entry.sourceKey == comic.sourceKey,
                );
                _openDetails(item);
              },
              menuBuilder: (comic) {
                final item = items.firstWhere(
                  (entry) =>
                      entry.comicId == comic.id &&
                      entry.sourceKey == comic.sourceKey,
                );
                return [
                  MenuEntry(
                    icon: Icons.info_outline_rounded,
                    text: 'Open comic details'.tl,
                    onClick: () => _openDetails(item),
                  ),
                  if (item.translated != null)
                    MenuEntry(
                      icon: Icons.delete_outline_rounded,
                      text: 'Delete all translations'.tl,
                      color: context.colorScheme.error,
                      onClick: () => _delete(item.translated!),
                    ),
                ];
              },
            ),
        ],
      ),
    );
  }
}
