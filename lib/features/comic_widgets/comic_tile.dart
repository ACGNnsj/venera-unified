import 'dart:math' as math;
import 'package:venera_unified/foundation/application_preferences.dart';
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

typedef ComicPageBuilder =
    Widget Function({
      required String id,
      required String sourceKey,
      String? cover,
      String? title,
      int? heroID,
      required bool useListCover,
    });

typedef AddComicFavoriteHandler =
    Future<void> Function(
      BuildContext context,
      List<Comic> comics, {
      bool Function()? isCurrent,
      VoidCallback? onAdded,
    });
typedef AddToCollectionHandler =
    void Function(BuildContext context, List<Comic> comics);
typedef ComicTileStateResolver = ComicTileState Function(Comic comic);
typedef ComicTileImageProviderResolver = ImageProvider? Function(Comic comic);
typedef ComicCoverReuseResolver = bool Function(Comic comic);
typedef ComicWidgetListenerRegistrar = void Function(VoidCallback listener);
typedef ComicFavoriteDisplayStateResolver =
    ComicFavoriteDisplayState Function();
typedef ComicKeywordRuleEditor =
    Future<void> Function(BuildContext context, KeywordRule rule);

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

/// Hides a comic tile's content until the reader taps it. Used for rules
/// that blur instead of removing the comic from the list.
class _BlurredTile extends StatefulWidget {
  const _BlurredTile({required this.child, this.message});

  final Widget child;
  final String? message;

  @override
  State<_BlurredTile> createState() => _BlurredTileState();
}

class _BlurredTileState extends State<_BlurredTile> {
  bool _revealed = false;

  @override
  Widget build(BuildContext context) {
    if (_revealed) return widget.child;
    return GestureDetector(
      onTap: () => setState(() => _revealed = true),
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          widget.child,
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                child: Center(
                  child: Text(
                    (widget.message ?? 'Hidden by keyword filters').tl,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.labelMedium,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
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
    _openComicPage(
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

  Widget _build(BuildContext context) {
    final state = _tileState(comic);
    final type = switch (displayMode) {
      ComicTileDisplayMode.detailed => 'detailed',
      ComicTileDisplayMode.gallery => 'gallery',
      null => GlobalPreferenceStore(
        appdata.settings,
      ).read(DiscoveryPreferences.comicDisplayMode),
    };

    Widget child = switch (type) {
      'detailed' => _buildDetailedMode(context, state),
      'gallery' => _buildGalleryMode(context),
      _ => _buildBriefMode(context, state),
    };

    // A blur rule keeps the tile in place but hides its content until the
    // reader taps it, which is how sibling builds treat flagged comics.
    if (comicKeywordMatch(comic)?.rule.action == KeywordRuleAction.blur) {
      child = _BlurredTile(child: child);
    } else {
      final guard = ContentGuard();
      if (guard.strength == ContentMaskStrength.blur &&
          guard.shouldMask(comic.sourceKey)) {
        child = _BlurredTile(message: 'R-18 · Tap to show', child: child);
      }
    }

    final isFavorite = state.isFavorite;
    final progressInDescription =
        type != 'gallery' && state.descriptionOverride != null;
    final historyPage = progressInDescription
        ? null
        : state.historyPage == 0
        ? 1
        : state.historyPage;
    final historyDescription = progressInDescription
        ? null
        : state.historyDescription;
    final hasUpdate = state.hasNewUpdate;

    if (!isFavorite && historyPage == null && !hasUpdate) {
      return child;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = type == 'gallery' && constraints.maxWidth < 88;
        final badgeSize = compact ? 18.0 : 24.0;
        final separateProgress =
            historyDescription != null &&
            state.historyCompactDescription != null;
        // Keep multi-line progress over the cover, not over the comic title.
        return Stack(
          children: [
            Positioned.fill(child: child),
            Positioned(
              left: type == 'detailed'
                  ? 16
                  : compact
                  ? 4
                  : 6,
              top: compact ? 6 : 8,
              right: type == 'detailed'
                  ? math.max(
                      16.0,
                      constraints.maxWidth -
                          16 -
                          (constraints.maxHeight - 16) * 0.68,
                    )
                  : compact
                  ? 4
                  : 6,
              child: Container(
                constraints: type == 'detailed'
                    ? BoxConstraints(
                        maxHeight: math.max(0.0, constraints.maxHeight - 16),
                      )
                    : null,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(4),
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isFavorite || hasUpdate || !separateProgress)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isFavorite)
                            Container(
                              height: badgeSize,
                              width: badgeSize,
                              color: Colors.green,
                              child: Icon(
                                Icons.bookmark_rounded,
                                size: badgeSize * 2 / 3,
                                color: Colors.white,
                              ),
                            ),
                          if (!separateProgress && historyDescription != null)
                            Flexible(
                              child: _ReadingProgressBadge(
                                historyDescription,
                                tooltip: state.historyTooltipDescription,
                              ),
                            ),
                          if (historyPage != null && historyDescription == null)
                            Container(
                              height: badgeSize,
                              color: Colors.blue.toOpacity(0.9),
                              constraints: BoxConstraints(minWidth: badgeSize),
                              padding: EdgeInsets.symmetric(
                                horizontal: compact ? 2 : 4,
                              ),
                              child: CustomPaint(
                                painter: _ReadingHistoryPainter(
                                  historyPage,
                                  state.historyMaxPage,
                                ),
                              ),
                            ),
                          if (hasUpdate)
                            _buildUpdateBadge(context, size: badgeSize),
                        ],
                      ),
                    if (separateProgress)
                      _ReadingProgressBadge(
                        historyDescription,
                        tooltip: state.historyTooltipDescription,
                        compactDescription: state.historyCompactDescription,
                      ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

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

  Widget _buildImageInner({
    ImageProvider? image,
    void Function(Object, StackTrace?)? onError,
  }) {
    final provider = image ?? _findImageProvider(comic);
    if (provider == null) {
      return const SizedBox();
    }
    // Decode the cover at the tile's own size: a full-resolution bitmap
    // per tile wastes memory, and the badges on top repaint on scroll.
    return ComicCoverImage(
      sourceKey: comic.sourceKey,
      id: comic.id,
      url: comic.cover,
      image: provider,
      enabled:
          comic.sourceKey != 'local' &&
          comic.cover.isNotEmpty &&
          !comic.cover.startsWith('file://'),
      useListCover: _comicCoverReuse(comic),
      builder: (image) => RepaintBoundary(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final cacheWidth = coverCacheWidth(
              logicalWidth: constraints.maxWidth,
              devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
            );
            return AnimatedImage(
              image: image,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              cacheWidth: cacheWidth,
              onError: onError,
            );
          },
        ),
      ),
    );
  }

  Widget _buildDetailedMode(BuildContext context, ComicTileState state) {
    return LayoutBuilder(
      builder: (context, constrains) {
        final height = constrains.maxHeight - 16;

        Widget image = Container(
          width: height * 0.68,
          height: double.infinity,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: context.colorScheme.outlineVariant,
                blurRadius: 1,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: buildImage(context),
        );

        if (heroID != null) {
          image = Hero(tag: "cover$heroID", child: image);
        }

        // Top-right: the outer Stack overlays the favourite / read-later /
        // history badges at the top-left, which would cover this marker on
        // exactly the collections most likely to be favourited.
        if (_isCollection) {
          image = Stack(
            children: [
              image,
              Positioned(right: 3, top: 3, child: _buildCollectionMarker()),
            ],
          );
        }

        return ClickInkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: _onTap,
          onLongPress: enableLongPressed ? () => _onLongPressed(context) : null,
          onSecondaryTapDown: enableContextMenu
              ? (detail) => onSecondaryTap(detail, context)
              : null,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 24, 8),
            child: Row(
              children: [
                image,
                SizedBox.fromSize(size: const Size(16, 5)),
                Expanded(
                  child: _ComicDescription(
                    title: comic.maxPage == null
                        ? comic.title.replaceAll("\n", "")
                        : "[${comic.maxPage}P]${comic.title.replaceAll("\n", "")}",
                    subtitle: comic.subtitle ?? '',
                    description: state.descriptionOverride ?? comic.description,
                    descriptionTooltip:
                        state.historyTooltipDescription ??
                        state.descriptionOverride,
                    badge: _effectiveBadge,
                    tags: comic.tags,
                    maxLines: 2,
                    enableTranslate:
                        ComicSource.find(
                          comic.sourceKey,
                        )?.enableTagsTranslate ??
                        false,
                    rating: comic.stars,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBriefMode(BuildContext context, ComicTileState state) {
    return LayoutBuilder(
      builder: (context, constraints) {
        Widget image = Container(
          decoration: BoxDecoration(
            color: context.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.toOpacity(0.2),
                blurRadius: 2,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: buildImage(context),
        );

        if (heroID != null) {
          image = Hero(tag: "cover$heroID", child: image);
        }

        return ClickInkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _onTap,
          onLongPress: enableLongPressed ? () => _onLongPressed(context) : null,
          onSecondaryTapDown: enableContextMenu
              ? (detail) => onSecondaryTap(detail, context)
              : null,
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: image),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: (() {
                        final subtitle = comic.subtitle
                            ?.replaceAll('\n', '')
                            .trim();
                        final description = state.descriptionOverride == null
                            ? comic.description
                            : state.historyCompactDescription ??
                                  state.descriptionOverride!;
                        final text = description.isNotEmpty
                            ? description.split('|').join('\n')
                            : (subtitle?.isNotEmpty == true ? subtitle : null);
                        final fortSize = constraints.maxWidth < 80
                            ? 8.0
                            : constraints.maxWidth < 150
                            ? 10.0
                            : 12.0;

                        if (text == null) {
                          return const SizedBox();
                        }

                        var children = <Widget>[];
                        var lines = text.split('\n');
                        lines.removeWhere((e) => e.trim().isEmpty);
                        if (lines.length > 3) {
                          lines = lines.sublist(0, 3);
                        }
                        for (var line in lines) {
                          children.add(
                            Container(
                              margin: const EdgeInsets.fromLTRB(2, 0, 2, 2),
                              padding: constraints.maxWidth < 80
                                  ? const EdgeInsets.fromLTRB(3, 1, 3, 1)
                                  : constraints.maxWidth < 150
                                  ? const EdgeInsets.fromLTRB(4, 2, 4, 2)
                                  : const EdgeInsets.fromLTRB(5, 2, 5, 2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.black.toOpacity(0.5),
                              ),
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth,
                              ),
                              child: Text(
                                line.displayText,
                                style: TextStyle(
                                  fontWeight: FontWeight.w500,
                                  fontSize: fortSize,
                                  color: Colors.white,
                                ),
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          );
                        }
                        final labels = Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: children,
                        );
                        if (state.descriptionOverride == null) return labels;
                        final tooltip =
                            state.historyTooltipDescription ??
                            state.descriptionOverride!;
                        return Tooltip(
                          message: tooltip,
                          child: Semantics(
                            label: tooltip,
                            excludeSemantics: true,
                            child: labels,
                          ),
                        );
                      })(),
                    ),
                    // Top-right for the same reason as detailed mode: the outer
                    // Stack's status badges own the top-left corner.
                    if (_isCollection)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: _buildCollectionMarker(
                          size: constraints.maxWidth < 80 ? 10 : 13,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: Text(
                  comic.title.replaceAll('\n', '').displayText,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ).paddingHorizontal(6).paddingVertical(8),
        );
      },
    );
  }

  Widget _buildGalleryMode(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 88;
        Widget image = Container(
          decoration: BoxDecoration(
            color: context.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.toOpacity(0.16),
                blurRadius: 2,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: buildImage(context),
        );

        if (heroID != null) {
          image = Hero(tag: 'cover$heroID', child: image);
        }

        return ClickInkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _onTap,
          onLongPress: enableLongPressed ? () => _onLongPressed(context) : null,
          onSecondaryTapDown: enableContextMenu
              ? (detail) => onSecondaryTap(detail, context)
              : null,
          child: Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(4, 5, 4, 4)
                : const EdgeInsets.fromLTRB(6, 8, 6, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _isCollection
                      ? Stack(
                          children: [
                            image,
                            Positioned(
                              right: 4,
                              top: 4,
                              child: _buildCollectionMarker(
                                size: compact ? 10 : 13,
                              ),
                            ),
                          ],
                        )
                      : image,
                ),
                SizedBox(height: compact ? 3 : 5),
                SizedBox(
                  height: compact ? 24 : 36,
                  child: Text(
                    comic.title.replaceAll('\n', '').displayText,
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 10 : 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<String> _splitText(String text) {
    // split text by comma, brackets
    var words = <String>[];
    var buffer = StringBuffer();
    var inBracket = false;
    String? prevBracket;
    for (var i = 0; i < text.length; i++) {
      var c = text[i];
      if (c == '[' || c == '(') {
        if (inBracket) {
          buffer.write(c);
        } else {
          if (buffer.isNotEmpty) {
            words.add(buffer.toString().trim());
            buffer.clear();
          }
          inBracket = true;
          prevBracket = c;
        }
      } else if (c == ']' || c == ')') {
        if (prevBracket == '[' && c == ']' || prevBracket == '(' && c == ')') {
          if (buffer.isNotEmpty) {
            words.add(buffer.toString().trim());
            buffer.clear();
          }
          inBracket = false;
        } else {
          buffer.write(c);
        }
      } else if (c == ',') {
        if (inBracket) {
          buffer.write(c);
        } else {
          words.add(buffer.toString().trim());
          buffer.clear();
        }
      } else {
        buffer.write(c);
      }
    }
    if (buffer.isNotEmpty) {
      words.add(buffer.toString().trim());
    }
    words.removeWhere((element) => element == "");
    words = words.toSet().toList();
    return words;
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

class _BlockComicDialog extends StatefulWidget {
  const _BlockComicDialog({
    required this.words,
    required this.tags,
    required this.ownerCurrent,
    this.onBlocked,
  });
  final List<String> words, tags;
  final bool Function() ownerCurrent;
  final VoidCallback? onBlocked;
  @override
  State<_BlockComicDialog> createState() => _BlockComicDialogState();
}

class _BlockComicDialogState extends SettingsSaveState<_BlockComicDialog> {
  final _words = <String>[];
  final _settings = KeywordSettingsStore(
    readSettings: () => appdata.settings,
    updateSettings: (change) => appdata.updateSettings(change),
  );

  void _block() {
    if (!acceptsSettingsChanges ||
        savingSettings ||
        hasSettingsSaveError ||
        _words.isEmpty ||
        !widget.ownerCurrent()) {
      return;
    }
    final rules = List<KeywordRule>.unmodifiable([
      for (final word in _words)
        KeywordRule.suggested(word, tag: widget.tags.contains(word)),
    ]);
    final callback = widget.onBlocked;
    saveSetting(
      BlockedKeywordList.comics,
      () => _settings.blockRules(BlockedKeywordList.comics, rules),
      onSaved: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !acceptsSettingsChanges ||
              !NavigationAdmission.allows(context) ||
              ModalRoute.of(context)?.isCurrent != true) {
            return;
          }
          if (widget.ownerCurrent()) {
            context.showMessage(message: 'Blocked'.tl);
            callback?.call();
          }
          if (mounted) leaveSettings();
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    ContentDialog(
      title: 'Block'.tl,
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(0, math.min(400, context.height - 136)),
        ),
        child: SingleChildScrollView(
          child: AbsorbPointer(
            absorbing: savingSettings || hasSettingsSaveError,
            child: ExcludeFocus(
              excluding: savingSettings || hasSettingsSaveError,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'New tags use Exact tag; short English abbreviations use Whole word. Existing rules are kept. Edit rules in Keyword blocking.'
                        .tl,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    runSpacing: 8,
                    spacing: 8,
                    children: [
                      for (final word in widget.words)
                        if (word.trim().isNotEmpty)
                          OptionChip(
                            text: widget.tags.contains(word)
                                ? word.translateTagIfNeed
                                : word,
                            isSelected: _words.contains(word),
                            onTap: () {
                              if (savingSettings || hasSettingsSaveError) {
                                return;
                              }
                              setState(() {
                                if (!_words.remove(word)) _words.add(word);
                              });
                            },
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ).paddingHorizontal(16),
      ),
      actions: [
        settingsSaveStatus,
        FilledButton(
          onPressed: savingSettings || hasSettingsSaveError || _words.isEmpty
              ? null
              : _block,
          child: Text('Block'.tl),
        ),
      ],
    ),
  );
}

class _ComicDescription extends StatelessWidget {
  const _ComicDescription({
    required this.title,
    required this.subtitle,
    required this.description,
    required this.enableTranslate,
    this.descriptionTooltip,
    this.badge,
    this.maxLines = 2,
    this.tags,
    this.rating,
  });

  final String title;
  final String subtitle;
  final String description;
  final String? descriptionTooltip;
  final String? badge;
  final List<String>? tags;
  final int maxLines;
  final bool enableTranslate;
  final double? rating;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: _buildDescription);

  Widget _buildDescription(BuildContext context, BoxConstraints constraints) {
    final displayTags = [
      for (final tag in tags ?? const <String>[])
        if (tag.removeAllBlank.isNotEmpty) tag.replaceAll('\n', ' '),
    ];
    double textHeight(String value, TextStyle style, int lines) {
      if (value.isEmpty) return 0;
      final painter = TextPainter(
        text: TextSpan(
          text: value,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: lines,
      )..layout(maxWidth: constraints.maxWidth);
      final height = painter.height;
      painter.dispose();
      return height;
    }

    const titleStyle = TextStyle(fontWeight: FontWeight.w500, fontSize: 14);
    const descriptionStyle = TextStyle(fontSize: 12);
    final lineHeight = textHeight('Mg', descriptionStyle, 1);
    final badgeText = badge == null || badge!.isEmpty
        ? null
        : '${badge![0].toUpperCase()}${badge!.substring(1).toLowerCase()}';
    final badgeHeight = badgeText == null
        ? 0.0
        : textHeight(badgeText, descriptionStyle, 1) + 8;
    final minimumDescriptionHeight = description.isEmpty ? 0.0 : lineHeight;
    final minimumFooterHeight = math.max(minimumDescriptionHeight, badgeHeight);
    var titleLines = maxLines;
    var titleHeight = textHeight(title.trim(), titleStyle, titleLines);
    while (titleLines > 1 &&
        titleHeight + 4 + minimumFooterHeight > constraints.maxHeight) {
      titleLines--;
      titleHeight = textHeight(title.trim(), titleStyle, titleLines);
    }
    final subtitleHeight = textHeight(
      subtitle,
      const TextStyle(fontSize: 10),
      1,
    );
    final showSubtitle =
        subtitle.isNotEmpty &&
        titleHeight + subtitleHeight + 4 + minimumFooterHeight <=
            constraints.maxHeight;
    final gap = math.min(
      4.0,
      math.max(0.0, constraints.maxHeight - titleHeight),
    );
    final footerSpace = math.max(
      0.0,
      constraints.maxHeight -
          titleHeight -
          (showSubtitle ? subtitleHeight : 0) -
          gap,
    );
    final showRating =
        rating != null &&
        footerSpace >=
            math.max(minimumFooterHeight, minimumDescriptionHeight + 18);
    final availableLines = footerSpace.isFinite && lineHeight > 0
        ? ((footerSpace - (showRating ? 18 : 0)) / lineHeight).floor()
        : 3;
    final descriptionLines = description.isEmpty
        ? 0
        : math.max(0, math.min(availableLines, displayTags.isEmpty ? 3 : 2));
    final showBadge = badgeText != null && footerSpace >= badgeHeight;
    Widget descriptionText = Text(
      description,
      style: descriptionStyle,
      maxLines: math.max(1, descriptionLines),
      overflow: TextOverflow.ellipsis,
    );
    if (descriptionTooltip != null) {
      descriptionText = Tooltip(
        message: descriptionTooltip!,
        excludeFromSemantics: true,
        child: Semantics(
          label: descriptionTooltip,
          excludeSemantics: true,
          child: descriptionText,
        ),
      );
    }
    var enableTranslate =
        appLocale.languageCode == 'zh' && this.enableTranslate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: Text(
            title.trim(),
            style: titleStyle,
            maxLines: titleLines,
            overflow: TextOverflow.ellipsis,
            softWrap: true,
          ),
        ),
        if (showSubtitle)
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 10.0,
              color: context.colorScheme.onSurface.toOpacity(0.7),
            ),
            maxLines: 1,
            softWrap: true,
            overflow: TextOverflow.ellipsis,
          ),
        SizedBox(height: gap),
        if (displayTags.isNotEmpty)
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxHeight < 22) {
                  return Container();
                }
                int cnt = (constraints.maxHeight - 22).toInt() ~/ 25;
                return Container(
                  clipBehavior: Clip.antiAlias,
                  height: 21 + cnt * 24,
                  width: double.infinity,
                  decoration: const BoxDecoration(),
                  child: Wrap(
                    runAlignment: WrapAlignment.start,
                    clipBehavior: Clip.antiAlias,
                    crossAxisAlignment: WrapCrossAlignment.end,
                    spacing: 4,
                    runSpacing: 3,
                    children: [
                      for (var s in displayTags)
                        Container(
                          height: 21,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          constraints: BoxConstraints(
                            maxWidth: constraints.maxWidth * 0.45,
                          ),
                          decoration: BoxDecoration(
                            color: s == "Unavailable"
                                ? context.colorScheme.errorContainer
                                : context.colorScheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            widthFactor: 1,
                            child: Text(
                              enableTranslate
                                  ? TagsTranslation.translateTag(s)
                                  : s.split(':').last,
                              style: const TextStyle(fontSize: 12),
                              softWrap: true,
                              overflow: TextOverflow.ellipsis,
                              maxLines: 1,
                            ),
                          ),
                        ),
                    ],
                  ),
                ).toAlign(Alignment.topCenter);
              },
            ),
          )
        else
          const Spacer(),
        if (descriptionLines > 0 || showRating || showBadge)
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (showRating) StarRating(value: rating!, size: 18),
                    if (descriptionLines > 0) descriptionText,
                  ],
                ),
              ),
              if (showBadge)
                Container(
                  padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.tertiaryContainer,
                    borderRadius: const BorderRadius.all(Radius.circular(8)),
                  ),
                  child: Center(
                    child: Text(
                      badgeText,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }
}

class _ReadingHistoryPainter extends CustomPainter {
  final int page;
  final int? maxPage;

  const _ReadingHistoryPainter(this.page, this.maxPage);

  @override
  void paint(Canvas canvas, Size size) {
    if (maxPage == null) {
      // 在中央绘制page
      final textPainter = TextPainter(
        text: TextSpan(
          text: "$page",
          style: TextStyle(fontSize: size.width * 0.8, color: Colors.white),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      textPainter.paint(
        canvas,
        Offset(
          (size.width - textPainter.width) / 2,
          (size.height - textPainter.height) / 2,
        ),
      );
    } else if (page == maxPage) {
      // 在中央绘制勾
      final paint = Paint()
        ..color = Colors.white
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      canvas.drawLine(
        Offset(size.width * 0.2, size.height * 0.5),
        Offset(size.width * 0.45, size.height * 0.75),
        paint,
      );
      canvas.drawLine(
        Offset(size.width * 0.45, size.height * 0.75),
        Offset(size.width * 0.85, size.height * 0.3),
        paint,
      );
    } else {
      // 在左上角绘制page, 在右下角绘制maxPage
      final textPainter = TextPainter(
        text: TextSpan(
          text: "$page",
          style: TextStyle(fontSize: size.width * 0.8, color: Colors.white),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter.layout();
      textPainter.paint(canvas, const Offset(0, 0));
      final textPainter2 = TextPainter(
        text: TextSpan(
          text: "/$maxPage",
          style: TextStyle(fontSize: size.width * 0.5, color: Colors.white),
        ),
        textDirection: TextDirection.ltr,
      );
      textPainter2.layout();
      textPainter2.paint(
        canvas,
        Offset(
          size.width - textPainter2.width,
          size.height - textPainter2.height,
        ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return oldDelegate is! _ReadingHistoryPainter ||
        oldDelegate.page != page ||
        oldDelegate.maxPage != maxPage;
  }
}

class _ReadingProgressBadge extends StatelessWidget {
  const _ReadingProgressBadge(
    this.description, {
    this.compactDescription,
    this.tooltip,
  });
  final String description;
  final String? compactDescription;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tooltip ?? description,
    child: Semantics(
      label: tooltip ?? description,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        color: context.colorScheme.primaryContainer,
        // Scale down instead of overflowing when large text makes two
        // compact lines taller than the allotted badge box.
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line
                  in compactDescription?.split('\n') ??
                      [description.replaceAll('\n', ' ')])
                Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.colorScheme.onPrimaryContainer,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class SimpleComicTile extends StatelessWidget {
  const SimpleComicTile({
    super.key,
    required this.comic,
    this.onTap,
    this.withTitle = false,
    this.heroID,
    this.gaplessPlayback = false,
  });

  final Comic comic;

  final void Function()? onTap;

  final bool withTitle;

  final int? heroID;

  final bool gaplessPlayback;

  @override
  Widget build(BuildContext context) {
    Widget buildCover() {
      var image = _findImageProvider(comic);
      if (image == null) {
        return const SizedBox();
      }
      return AnimatedImage(
        image: image,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        gaplessPlayback: gaplessPlayback,
      );
    }

    // A collection's cover arrives asynchronously the first time its members
    // load, so this tile has to rebuild when the store fills it in.
    Widget child =
        isComicCollectionSourceKey(comic.sourceKey) &&
            _comicCollectionChanges != null
        ? ListenableBuilder(
            listenable: _comicCollectionChanges!,
            builder: (context, _) => buildCover(),
          )
        : buildCover();

    child = Container(
      width: 98,
      height: 136,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        color: Theme.of(context).colorScheme.secondaryContainer,
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );

    // Same marker as the list tiles, but top-right: the favourite and
    // read-later badges already own the top-left corner of this tile.
    if (isComicCollectionSourceKey(comic.sourceKey)) {
      child = Stack(
        children: [
          child,
          Positioned(right: 3, top: 3, child: _buildCollectionMarker()),
        ],
      );
    }

    final state = _tileState(comic);
    if (state.hasNewUpdate || state.historyDescription != null) {
      child = Stack(
        children: [
          child,
          if (state.hasNewUpdate)
            Positioned(
              left: 0,
              top: 0,
              child: Container(
                decoration: const BoxDecoration(
                  borderRadius: BorderRadius.only(
                    bottomRight: Radius.circular(4),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: _buildUpdateBadge(context),
              ),
            ),
          if (state.historyDescription case final description?)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _ReadingProgressBadge(
                description,
                compactDescription: state.historyCompactDescription,
                tooltip: state.historyTooltipDescription,
              ),
            ),
        ],
      );
    }

    if (heroID != null) {
      child = Hero(tag: "cover$heroID", child: child);
    }

    child = AnimatedTapRegion(
      borderRadius: 8,
      onTap:
          onTap ??
          () {
            _openComicPage(
              context: context,
              id: comic.id,
              sourceKey: comic.sourceKey,
              cover: comic.cover,
              title: comic.title,
              heroID: heroID,
              useListCover: _comicCoverReuse(comic),
            );
          },
      child: child,
    );

    if (withTitle) {
      child = Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          child,
          const SizedBox(height: 4),
          SizedBox(
            width: 92,
            child: Center(
              child: Text(
                comic.title.replaceAll('\n', '').displayText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      );
    }

    return child;
  }
}
