import 'dart:math' as math;

import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/comic_cover_store.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/global_preference_store.dart';
import 'package:venera_unified/foundation/keyword_settings_store.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';
import 'package:venera_unified/foundation/navigation_admission.dart';
import 'package:venera_unified/foundation/opencc.dart';
import 'package:venera_unified/components/settings_save_state.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/comic_cover.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/components/image.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/select.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/routing/app_navigation.dart';
import 'package:venera_unified/foundation/app_locale.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/content_guard.dart';
import 'package:venera_unified/foundation/extensions.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

import 'rating.dart';

part 'comic_tile_builders.dart';
part 'comic_tile_modes.dart';
part 'comic_tile_widgets.dart';

typedef ComicPageBuilder = Widget Function({
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  required bool useListCover,
});

typedef ComicEntryOpener = void Function({
  BuildContext? context,
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  required bool useListCover,
});

typedef AddComicFavoriteHandler = Future<void> Function(
  BuildContext context,
  List<Comic> comics, {
  bool Function()? isCurrent,
  VoidCallback? onAdded,
});

typedef AddToCollectionHandler = void Function(
  BuildContext context,
  List<Comic> comics,
);

typedef ComicTileStateResolver = ComicTileState Function(Comic comic);

typedef ComicTileImageProviderResolver = ImageProvider? Function(Comic comic);

typedef ComicCoverReuseResolver = bool Function(Comic comic);

typedef ComicWidgetListenerRegistrar = void Function(VoidCallback listener);

typedef ComicFavoriteDisplayStateResolver =
    ComicFavoriteDisplayState Function();

typedef ComicKeywordRuleEditor = Future<void> Function(
  BuildContext context,
  KeywordRule rule,
);

/// Resolves a collection's current cover facts for tile rendering, or null
/// when the collection (or the backing store) is unavailable.
typedef ComicCollectionCoverResolver =
    ({String sourceKey, String cover, bool hasMembers})? Function(String id);

class ComicTileState {
  const ComicTileState({
    this.isFavorite = false,
    this.historyPage,
    this.historyMaxPage,
    this.historyDescription,
    this.historyTooltipDescription,
    this.historyCompactDescription,
    this.descriptionOverride,
    this.hasNewUpdate = false,
  });

  final bool isFavorite;
  final int? historyPage;
  final int? historyMaxPage;
  final String? historyDescription;
  final String? historyTooltipDescription;
  final String? historyCompactDescription;
  final String? descriptionOverride;
  final bool hasNewUpdate;
}

class ComicFavoriteDisplayState {
  const ComicFavoriteDisplayState({
    this.isGallery = false,
    this.galleryColumns,
  });

  final bool isGallery;
  final int? galleryColumns;
}

ComicPageBuilder? _comicPageBuilder;

ComicEntryOpener? _comicEntryOpener;

AddComicFavoriteHandler? _addComicFavoriteHandler;

AddToCollectionHandler? _addToCollectionHandler;

ComicTileStateResolver? _comicTileStateResolver;

ComicTileImageProviderResolver? _comicTileImageProviderResolver;

ComicCoverReuseResolver? _comicCoverReuseResolver;

ComicWidgetListenerRegistrar? _addComicWidgetStateListener;

ComicWidgetListenerRegistrar? _removeComicWidgetStateListener;

ComicFavoriteDisplayStateResolver? _comicFavoriteDisplayStateResolver;

ComicKeywordRuleEditor? _comicKeywordRuleEditor;

ComicCollectionCoverResolver? _comicCollectionCoverResolver;

Listenable? _comicCollectionChanges;

void configureComicWidgets({
  ComicPageBuilder? comicPageBuilder,
  ComicEntryOpener? openEntry,
  AddComicFavoriteHandler? addFavorite,
  AddToCollectionHandler? addToCollection,
  ComicTileStateResolver? tileStateResolver,
  ComicTileImageProviderResolver? tileImageProviderResolver,
  ComicCoverReuseResolver? comicCoverReuseResolver,
  ComicWidgetListenerRegistrar? addStateListener,
  ComicWidgetListenerRegistrar? removeStateListener,
  ComicFavoriteDisplayStateResolver? favoriteDisplayStateResolver,
  ComicKeywordRuleEditor? keywordRuleEditor,
  ComicCollectionCoverResolver? collectionCoverResolver,
  Listenable? collectionChanges,
}) {
  _comicPageBuilder = comicPageBuilder;
  _comicEntryOpener = openEntry;
  _addComicFavoriteHandler = addFavorite;
  _addToCollectionHandler = addToCollection;
  _comicTileStateResolver = tileStateResolver;
  _comicTileImageProviderResolver = tileImageProviderResolver;
  _comicCoverReuseResolver = comicCoverReuseResolver;
  _addComicWidgetStateListener = addStateListener;
  _removeComicWidgetStateListener = removeStateListener;
  _comicFavoriteDisplayStateResolver = favoriteDisplayStateResolver;
  _comicKeywordRuleEditor = keywordRuleEditor;
  _comicCollectionCoverResolver = collectionCoverResolver;
  _comicCollectionChanges = collectionChanges;
}

ComicKeywordRuleEditor? get comicKeywordRuleEditor => _comicKeywordRuleEditor;

void addComicWidgetStateListener(VoidCallback listener) {
  _addComicWidgetStateListener?.call(listener);
}

void removeComicWidgetStateListener(VoidCallback listener) {
  _removeComicWidgetStateListener?.call(listener);
}

ComicFavoriteDisplayState comicFavoriteDisplayState() {
  return _comicFavoriteDisplayStateResolver?.call() ??
      const ComicFavoriteDisplayState();
}

Widget _buildComicPage({
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  required bool useListCover,
}) {
  final builder =
      _comicPageBuilder ??
      (throw StateError("Comic page builder is not configured."));
  return builder(
    id: id,
    sourceKey: sourceKey,
    cover: cover,
    title: title,
    heroID: heroID,
    useListCover: useListCover,
  );
}

void _openComicPage({
  BuildContext? context,
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  bool? useListCover,
}) {
  final targetContext =
      context ?? appNavigation.mainNavigatorKey?.currentContext;
  final reuse =
      useListCover ??
      (sourceKey != 'local' &&
          cover != null &&
          cover.isNotEmpty &&
          !cover.startsWith('file://'));
  targetContext?.to(
    () => _buildComicPage(
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
      useListCover: reuse,
    ),
  );
}

void _openComicEntry({
  BuildContext? context,
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  bool? useListCover,
}) {
  final opener = _comicEntryOpener;
  if (opener != null) {
    final reuse =
        useListCover ??
        (sourceKey != 'local' &&
            cover != null &&
            cover.isNotEmpty &&
            !cover.startsWith('file://'));
    opener(
      context: context,
      id: id,
      sourceKey: sourceKey,
      cover: cover,
      title: title,
      heroID: heroID,
      useListCover: reuse,
    );
    return;
  }
  _openComicPage(
    context: context,
    id: id,
    sourceKey: sourceKey,
    cover: cover,
    title: title,
    heroID: heroID,
    useListCover: useListCover,
  );
}

/// Opens the configured comic details page on the navigator that owns [context].
///
/// Callers inside a dialog should pass their own context so the details route
/// is pushed above that dialog instead of behind it.
void openComicPage({
  required BuildContext context,
  required String id,
  required String sourceKey,
  String? cover,
  String? title,
  int? heroID,
  bool? useListCover,
}) {
  _openComicPage(
    context: context,
    id: id,
    sourceKey: sourceKey,
    cover: cover,
    title: title,
    heroID: heroID,
    useListCover: useListCover,
  );
}

bool _comicCoverReuse(Comic comic) =>
    _comicCoverReuseResolver?.call(comic) ??
    (comic.sourceKey != 'local' &&
        comic.cover.isNotEmpty &&
        !comic.cover.startsWith('file://'));

Future<void> addComicsToFavorites(
  BuildContext context,
  List<Comic> comics, {
  bool Function()? isCurrent,
  VoidCallback? onAdded,
}) {
  final handler =
      _addComicFavoriteHandler ??
      (throw StateError("Add comic favorite handler is not configured."));
  return handler(context, comics, isCurrent: isCurrent, onAdded: onAdded);
}

void _addComicToCollection(BuildContext context, List<Comic> comics) {
  final handler =
      _addToCollectionHandler ??
      (throw StateError("Add to collection handler is not configured."));
  return handler(context, comics);
}

final _warmingCollectionCovers = <String>{};

/// Loads a collection's members once so their titles and covers land in the
/// store, then rebuilds the tiles that are waiting on it.
void _warmCollectionCover(String collectionId, String sourceKey) {
  if (!_warmingCollectionCovers.add(collectionId)) return;
  Future.microtask(() async {
    try {
      final source = ComicSource.find(sourceKey);
      await source?.loadComicInfo?.call(collectionId);
    } catch (e) {
      Log.error('ComicCollection', 'Cover warm-up failed: $e');
    } finally {
      _warmingCollectionCovers.remove(collectionId);
    }
  });
}

/// Resolves the image provider used by [ComicTile.buildImage].
ImageProvider? comicTileImageProvider(Comic comic) => _findImageProvider(comic);

ImageProvider? _findImageProvider(Comic comic) {
  // A collection's cover is resolved from the store, not from the passed-in
  // comic: a favourite or history row froze whatever the cover was when it was
  // recorded, which is empty when the collection was favourited before its
  // members had ever loaded. The store always holds the current one.
  if (isComicCollectionSourceKey(comic.sourceKey)) {
    final collection = _comicCollectionCoverResolver?.call(comic.id);
    final cover = collection?.cover ?? comic.cover;
    if (cover.isEmpty) {
      // Nothing cached yet, which happens when a collection is favourited
      // before it has ever been opened. Warming it fills the member caches (and
      // so the cover) for the next build.
      if (collection != null && collection.hasMembers) {
        _warmCollectionCover(comic.id, collection.sourceKey);
      }
      return null;
    }
    // The cover belongs to a member, so image loading has to go through the
    // collection's source to pick up that member's auth headers.
    return CachedImageProvider(
      cover,
      sourceKey: collection?.sourceKey ?? comic.sourceKey,
      cid: comic.id,
      maxWidth: 600,
    );
  }
  return _comicTileImageProviderResolver?.call(comic);
}

ComicTileState _tileState(Comic comic) {
  return _comicTileStateResolver?.call(comic) ?? const ComicTileState();
}

Widget _buildUpdateBadge(BuildContext context, {double size = 24}) {
  return Container(
    height: size,
    width: size,
    color: Colors.deepOrange.shade700,
    child: Icon(Icons.update, size: size * 2 / 3, color: Colors.white),
  );
}

Widget _buildCollectionMarker({double size = 13}) {
  return Container(
    padding: const EdgeInsets.all(3),
    decoration: BoxDecoration(
      color: Colors.black.toOpacity(0.55),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Icon(Icons.library_books_outlined, size: size, color: Colors.white),
  );
}

enum ComicTileDisplayMode { detailed, gallery }

/// Keyword match for this comic, or null when no rule applies.
KeywordMatch? comicKeywordMatch(Comic item, {KeywordFilter? filter}) {
  final current = filter ?? KeywordFilter.fromSettings(appdata.settings);
  if (current.rules.isEmpty) return null;
  return current.comicMatch(
    title: item.title,
    subtitle: item.subtitle,
    description: item.description,
    tags: item.tags ?? const [],
    comicId: '${item.sourceKey}@${item.id}',
  );
}

class ComicTile extends StatelessWidget {
  const ComicTile({
    super.key,
    required this.comic,
    this.enableLongPressed = true,
    this.enableContextMenu = true,
    this.badge,
    this.menuOptions,
    this.onTap,
    this.onLongPressed,
    this.onBlocked,
    this.heroID,
    this.displayMode,
    this.galleryProgress,
  });

  final Comic comic;

  final bool enableLongPressed;

  final bool enableContextMenu;

  final String? badge;

  final List<MenuEntry>? menuOptions;

  final VoidCallback? onTap;

  final VoidCallback? onLongPressed;

  final VoidCallback? onBlocked;

  final int? heroID;

  final ComicTileDisplayMode? displayMode;

  final String? galleryProgress;

  // Allow two lines of progress, matching the badge padding. Compact columns
  // can shrink the badge to their width without taking space from the cover.
  static double galleryProgressHeight(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(12).clamp(10, 20) * 2.8 + 6;

  bool get _isCollection => isComicCollectionSourceKey(comic.sourceKey);

  /// Badge text for the tile. A collection gets its own label instead of a
  /// source name (its members may come from several sources), so it is
  /// recognisable in a list without opening it. An explicit [badge] from the
  /// host still wins.
  String? get _effectiveBadge {
    if (badge != null) return badge;
    if (_isCollection) return 'Collection'.tl;
    return comic.language;
  }

  /// Corner marker drawn over the cover of a collection: the text badge only
  /// exists in detailed mode, and a cover marker is what makes a collection
  /// recognisable at a glance either way.

  void _onTap() {
    if (onTap != null) {
      onTap!();
      return;
    }
    _openComicEntry(
      id: comic.id,
      sourceKey: comic.sourceKey,
      cover: comic.cover,
      title: comic.title,
      heroID: heroID,
      useListCover: _comicCoverReuse(comic),
    );
  }

  void _onLongPressed(BuildContext context) {
    if (onLongPressed != null) {
      onLongPressed!();
      return;
    }
    onLongPress(context);
  }

  void onLongPress(BuildContext context) {
    var renderBox = context.findRenderObject() as RenderBox;
    var size = renderBox.size;
    var location = renderBox.localToGlobal(
      Offset((size.width - 242) / 2, size.height / 2),
    );
    showMenu(location, context);
  }

  void onSecondaryTap(TapDownDetails details, BuildContext context) {
    showMenu(details.globalPosition, context);
  }

  void showMenu(Offset location, BuildContext context) {
    ContextMenuRegion.of(context).show(context, location, [
      MenuEntry(
        icon: Icons.chrome_reader_mode_outlined,
        text: 'Details'.tl,
        onClick: () {
          _openComicPage(
            id: comic.id,
            sourceKey: comic.sourceKey,
            cover: comic.cover,
            title: comic.title,
            useListCover: _comicCoverReuse(comic),
          );
        },
      ),
      MenuEntry(
        icon: Icons.copy,
        text: 'Copy Title'.tl,
        onClick: () {
          Clipboard.setData(ClipboardData(text: comic.title));
          appNavigation.rootContext.showMessage(message: 'Title copied'.tl);
        },
      ),
      MenuEntry(
        icon: Icons.stars_outlined,
        text: 'Add to favorites'.tl,
        onClick: () {
          addComicsToFavorites(context, [comic]);
        },
      ),
      // A collection cannot hold another collection, so the entry is hidden
      // rather than shown and refused.
      if (!_isCollection)
        MenuEntry(
          icon: Icons.library_books_outlined,
          text: 'Add to collection'.tl,
          onClick: () {
            _addComicToCollection(context, [comic]);
          },
        ),
      MenuEntry(
        icon: Icons.block,
        text: 'Block'.tl,
        onClick: () => block(context),
      ),
      ...?menuOptions,
    ]);
  }

  @override
  Widget build(BuildContext context) => ContextMenuRegion(
    identity: comic,
    builder: (context, _) => _build(context),
  );

  Widget buildImage(
    BuildContext context, {
    ImageProvider? image,
    void Function(Object, StackTrace?)? onError,
  }) {
    // A collection's cover arrives asynchronously the first time its members
    // load, so this tile has to rebuild when the store fills it in.
    if (_isCollection && _comicCollectionChanges != null) {
      return ListenableBuilder(
        listenable: _comicCollectionChanges!,
        builder: (context, _) =>
            _buildImageInner(image: image, onError: onError),
      );
    }
    return _buildImageInner(image: image, onError: onError);
  }

  void block(BuildContext comicTileContext) {
    if (!NavigationAdmission.allows(comicTileContext)) return;
    final owner = comicTileContext.widget;
    final route = ModalRoute.of(comicTileContext);
    bool ownerCurrent() =>
        comicTileContext.mounted &&
        identical(comicTileContext.widget, owner) &&
        (route == null || route.isActive) &&
        NavigationAdmission.allows(comicTileContext);
    final tags = List<String>.of(comic.tags ?? const []);
    final words = [
      ..._splitText(comic.title),
      if (comic.subtitle != null && comic.subtitle != '') comic.subtitle!,
      ...tags,
    ];
    final work = comicTileContext
        .getInheritedWidgetOfExactType<SettingsSaveScope>()
        ?.work;
    showDialog<void>(
      context: comicTileContext,
      animationStyle: MediaQuery.disableAnimationsOf(comicTileContext)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) {
        final dialog = _BlockComicDialog(
          words: words,
          tags: tags,
          ownerCurrent: ownerCurrent,
          onBlocked: onBlocked,
        );
        return work == null
            ? dialog
            : SettingsSaveScope(work: work, child: dialog);
      },
    );
  }
}
