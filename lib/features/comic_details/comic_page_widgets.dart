import 'package:flutter/material.dart';
import 'package:shimmer_animation/shimmer_animation.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/comic_detail_action_button.dart';
import 'package:venera_unified/components/image.dart';
import 'package:venera_unified/components/layout.dart';
import 'package:venera_unified/features/comic_details/last_reading.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/favorites/favorites_scope.dart';
import 'package:venera_unified/features/history/history.dart';
import 'package:venera_unified/features/reader/pre_translation_tasks.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/foundation/opencc.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

class ComicActionsBar extends StatelessWidget {
  const ComicActionsBar({
    super.key,
    required this.comic,
    required this.comicSource,
    required this.history,
    required this.dataIsLiked,
    required this.likesCount,
    required this.isLiked,
    required this.isLiking,
    required this.isFavorite,
    required this.isAddToLocalFav,
    required this.readLaterAction,
    required this.likeOrUnlike,
    required this.openFavPanel,
    required this.quickFavorite,
    required this.showComments,
    required this.share,
    required this.download,
    required this.continueRead,
    required this.read,
    this.onPreTranslate,
    this.onTranslationMenu,
  });

  final ComicDetails comic;

  final ComicSource comicSource;

  final History? history;

  final bool? dataIsLiked;

  final int? likesCount;

  final bool isLiked;

  final bool isLiking;

  final bool isFavorite;

  final bool isAddToLocalFav;

  final Widget readLaterAction;

  final VoidCallback likeOrUnlike;

  final VoidCallback openFavPanel;

  final VoidCallback quickFavorite;

  final VoidCallback showComments;

  final VoidCallback share;

  final VoidCallback download;

  final VoidCallback continueRead;

  final VoidCallback read;

  final VoidCallback? onPreTranslate;

  final VoidCallback? onTranslationMenu;

  @override
  Widget build(BuildContext context) {
    bool hasHistory =
        history != null &&
        (history!.ep > 1 || history!.page > 1 || history!.chapterId != null);
    bool hasUpdate = FavoritesScope.read(context)
        .hasNewUpdate(comic.id, comic.comicType);

    Widget buildMainButtonChild(IconData icon, String text) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
        ],
      );
    }

    return SliverLazyToBoxAdapter(
      child: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                if (dataIsLiked != null)
                  ComicDetailActionButton(
                    icon: const Icon(Icons.favorite_border),
                    activeIcon: const Icon(Icons.favorite),
                    isActive: isLiked,
                    text:
                        ((likesCount != null)
                                ? (likesCount! + (isLiked ? 1 : 0))
                                : (isLiked ? 'Liked'.tl : 'Like'.tl))
                            .toString(),
                    isLoading: isLiking,
                    onPressed: likeOrUnlike,
                    iconColor: context.useTextColor(Colors.red),
                  ),
                ComicDetailActionButton(
                  icon: const Icon(Icons.bookmark_outline_outlined),
                  activeIcon: const Icon(Icons.bookmark),
                  isActive: isFavorite || isAddToLocalFav,
                  text: 'Favorite'.tl,
                  onPressed: openFavPanel,
                  onLongPressed: quickFavorite,
                  iconColor: context.useTextColor(Colors.purple),
                ),
                readLaterAction,
                if (comicSource.commentsLoader != null)
                  ComicDetailActionButton(
                    icon: const Icon(Icons.comment),
                    text: (comic.commentCount ?? 'Comments'.tl).toString(),
                    onPressed: showComments,
                    iconColor: context.useTextColor(Colors.green),
                  ),
                if (onPreTranslate != null)
                  ListenableBuilder(
                    listenable: PreTranslationTaskManager.instance,
                    builder: (context, _) {
                      final task = PreTranslationTaskManager.instance
                          .runningTaskFor(comic.id, comic.sourceKey);
                      final translating = 'Translating'.tl;
                      var label = translating;
                      if (task != null && task.total != 0) {
                        final pct = (task.progress * 100)
                            .clamp(0, 100)
                            .toStringAsFixed(0);
                        label = '$translating $pct%';
                      }
                      // Reserve the wider active width outside the idle button.
                      return IndexedStack(
                        alignment: AlignmentDirectional.centerStart,
                        index: task == null ? 0 : 1,
                        children: [
                          ComicDetailActionButton(
                            icon: const Icon(Icons.translate_rounded),
                            text: 'Pre-translate'.tl,
                            onPressed: onPreTranslate!,
                            onLongPressed: onTranslationMenu,
                            iconColor: context.useTextColor(Colors.teal),
                          ),
                          ComicDetailActionButton(
                            icon: const Icon(Icons.translate_rounded),
                            isActive: true,
                            text: label,
                            reserveText: '$translating 100%',
                            onPressed: onPreTranslate!,
                            onLongPressed: onTranslationMenu,
                            iconColor: context.useTextColor(Colors.teal),
                          ),
                        ],
                      );
                    },
                  ),
                ComicDetailActionButton(
                  icon: const Icon(Icons.share),
                  text: 'Share'.tl,
                  onPressed: share,
                  iconColor: context.useTextColor(Colors.blue),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: download,
                      child: buildMainButtonChild(
                        Icons.download,
                        "Download".tl,
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: hasHistory
                        ? FilledButton(
                            onPressed: continueRead,
                            child: buildMainButtonChild(
                              Icons.menu_book,
                              "Continue".tl,
                            ),
                          )
                        : FilledButton(
                            onPressed: read,
                            child: buildMainButtonChild(
                              Icons.play_circle_outline,
                              "Read".tl,
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ).paddingHorizontal(16).paddingVertical(8),
          if (hasUpdate)
            ComicStatusPill(
              icon: Icons.update,
              iconColor: context.useTextColor(Colors.deepOrange),
              text: "Updated since last reading".tl,
            ).toAlign(Alignment.centerLeft),
          if (hasHistory)
            ComicStatusPill(
              icon: Icons.history,
              iconColor: context.useTextColor(Colors.teal),
              text: comicLastReadingText(history!, comic.chapters),
            ).toAlign(Alignment.centerLeft),
          const Divider(),
        ],
      ).paddingTop(16),
    );
  }
}

class ComicStatusPill extends StatelessWidget {
  const ComicStatusPill({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.text,
  });

  final IconData icon;

  final Color iconColor;

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: context.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: iconColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 4),
        ],
      ),
    );
  }
}

class ComicPageLoadingPlaceHolder extends StatelessWidget {
  const ComicPageLoadingPlaceHolder({
    super.key,
    this.cover,
    this.title,
    required this.sourceKey,
    required this.cid,
    this.heroID,
  });

  final String? cover;

  final String? title;

  final String sourceKey;

  final String cid;

  final int? heroID;

  @override
  Widget build(BuildContext context) {
    Widget buildContainer(
      double? width,
      double? height, {
      Color? color,
      double? radius,
    }) {
      return Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: color ?? context.colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(radius ?? 4),
        ),
      );
    }

    return Shimmer(
      color: context.isDarkMode ? Colors.grey.shade700 : Colors.white,
      child: Column(
        children: [
          Appbar(title: Text(""), backgroundColor: context.colorScheme.surface),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 16),
              buildImage(context),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (title != null)
                      Text((title ?? "").displayText, style: ts.s18)
                    else
                      buildContainer(200, 25),
                    const SizedBox(height: 8),
                    buildContainer(80, 20),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (context.width < changePoint)
            Row(
              children: [
                Expanded(child: buildContainer(null, 36, radius: 18)),
                const SizedBox(width: 16),
                Expanded(child: buildContainer(null, 36, radius: 18)),
              ],
            ).paddingHorizontal(16),
          const Divider(),
          const SizedBox(height: 8),
          Center(
            child: CircularProgressIndicator(
              strokeWidth: 2.4,
              value: MediaQuery.disableAnimationsOf(context) ? 0.5 : null,
            ).fixHeight(24).fixWidth(24),
          ),
        ],
      ),
    );
  }

  Widget buildImage(BuildContext context) {
    Widget child;
    if (cover?.trim().isNotEmpty == true) {
      child = AnimatedImage(
        image: CachedImageProvider(
          cover!,
          sourceKey: sourceKey,
          cid: cid,
          maxWidth: 360,
          maxHeight: 480,
        ),
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
      );
    } else {
      child = const SizedBox();
    }

    return Hero(
      tag: "cover$heroID",
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: context.colorScheme.outlineVariant,
              blurRadius: 1,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        height: 144,
        width: 144 * 0.72,
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}
