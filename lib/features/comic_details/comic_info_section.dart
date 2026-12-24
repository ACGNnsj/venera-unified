import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/components/layout.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/features/comic_collection/comic_collection_store.dart';
import 'package:venera_unified/features/comic_details/comic_page.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/keyword_filter.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

bool isReadOnlyComicInfoNamespace(String namespace) {
  final key = namespace.trim().toLowerCase();
  const readOnlyNamespaces = {
    'views',
    'view',
    'view count',
    'view_count',
    'viewcount',
    '浏览量',
    '浏览次数',
    '观看数',
    '觀看數',
    '阅读量',
    '閱讀量',
    '更新',
    '最後更新',
    '最后更新',
    'update',
    'last update',
  };
  return readOnlyNamespaces.contains(key);
}

class ComicInfoSection extends StatelessWidget {
  const ComicInfoSection({
    super.key,
    required this.comic,
    required this.comicSource,
    required this.contextMenus,
    required this.starRating,
    required this.onTapTag,
    required this.onLongPressTag,
    required this.enableTranslation,
    required this.keywordFilter,
    required this.comicKey,
  });

  final ComicDetails comic;

  final ComicSource comicSource;

  final MenuRouteController contextMenus;

  final VoidCallback starRating;

  final void Function(String tag, String namespace) onTapTag;

  final void Function(String tag, String namespace, BuildContext context)
  onLongPressTag;

  final bool enableTranslation;

  final KeywordFilter keywordFilter;

  final String comicKey;

  @override
  Widget build(BuildContext context) {
    if (comic.tags.isEmpty &&
        comic.uploader == null &&
        comic.uploadTime == null &&
        comic.uploadTime == null &&
        comic.maxPage == null) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }

    int i = 0;

    Widget buildTag({
      required String text,
      VoidCallback? onTap,
      void Function(BuildContext context)? onLongPress,
      bool isTitle = false,
    }) {
      Color color;
      if (isTitle) {
        const colors = [
          Colors.blue,
          Colors.cyan,
          Colors.red,
          Colors.pink,
          Colors.purple,
          Colors.indigo,
          Colors.teal,
          Colors.green,
          Colors.lime,
          Colors.yellow,
        ];
        color = context.useBackgroundColor(colors[(i++) % (colors.length)]);
      } else {
        color = context.colorScheme.surfaceContainerLow;
      }

      final borderRadius = BorderRadius.circular(12);

      const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 6);

      if (onTap != null) {
        return Builder(
          builder: (tagContext) {
            return Material(
              color: color,
              borderRadius: borderRadius,
              child: ClickInkWell(
                borderRadius: borderRadius,
                onTap: onTap,
                onLongPress: () {
                  if (onLongPress != null) {
                    onLongPress(tagContext);
                  } else {
                    Clipboard.setData(ClipboardData(text: text));
                    context.showMessage(message: "Copied".tl);
                  }
                },
                onSecondaryTapDown: (details) {
                  contextMenus.show(tagContext, details.globalPosition, [
                    MenuEntry(
                      icon: Icons.remove_red_eye,
                      text: "View".tl,
                      onClick: onTap,
                    ),
                    MenuEntry(
                      icon: Icons.copy,
                      text: "Copy".tl,
                      onClick: () {
                        Clipboard.setData(ClipboardData(text: text));
                        context.showMessage(message: "Copied".tl);
                      },
                    ),
                  ]);
                },
                child: Text(text).padding(padding),
              ),
            );
          },
        );
      } else {
        return Container(
          decoration: BoxDecoration(color: color, borderRadius: borderRadius),
          child: Text(text).padding(padding),
        );
      }
    }

    String formatTime(String time) {
      if (int.tryParse(time) != null) {
        var t = int.tryParse(time);
        if (t! > 1000000000000) {
          return DateTime.fromMillisecondsSinceEpoch(
            t,
          ).toString().substring(0, 19);
        } else {
          return DateTime.fromMillisecondsSinceEpoch(
            t * 1000,
          ).toString().substring(0, 19);
        }
      }
      if (time.contains('T') || time.contains('Z')) {
        var t = DateTime.parse(time);
        return t.toString().substring(0, 19);
      }
      return time;
    }

    /// Dims a tag that a keyword rule blocks, keeping the row readable.
    Widget dimBlockedTag({required bool blocked, required Widget child}) {
      if (!blocked) return child;
      return Opacity(
        opacity: 0.35,
        child: Tooltip(message: 'Hidden by keyword filters'.tl, child: child),
      );
    }

    Widget buildWrap({required List<Widget> children}) {
      return Wrap(
        runSpacing: 8,
        spacing: 8,
        children: children,
      ).paddingHorizontal(16).paddingBottom(8);
    }

    bool isBlockedTag(String namespace, String tag) =>
        keywordFilter.blocksTag('$namespace:$tag', comicId: comicKey);

    return SliverLazyToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ListTile(title: Text("Information".tl)),
          if (comic.stars != null)
            Row(
              children: [
                StarRating(value: comic.stars!, size: 24, onTap: starRating),
                const SizedBox(width: 8),
                Text(comic.stars!.toStringAsFixed(2)),
              ],
            ).paddingLeft(16).paddingVertical(8),
          for (var e in comic.tags.entries)
            buildWrap(
              children: [
                if (e.value.isNotEmpty)
                  buildTag(text: e.key.ts(comicSource.key), isTitle: true),
                for (var tag in e.value)
                  dimBlockedTag(
                    blocked: isBlockedTag(e.key, tag),
                    child: buildTag(
                      text: enableTranslation
                          ? TagsTranslation.translationTagWithNamespace(
                              tag,
                              e.key.toLowerCase(),
                            )
                          : tag,
                      onTap: isReadOnlyComicInfoNamespace(e.key)
                          ? null
                          : () => onTapTag(tag, e.key),
                      onLongPress: isReadOnlyComicInfoNamespace(e.key)
                          ? null
                          : (tagContext) =>
                                onLongPressTag(tag, e.key, tagContext),
                    ),
                  ),
              ],
            ),
          if (comic.uploader != null)
            buildWrap(
              children: [
                buildTag(text: 'Uploader'.tl, isTitle: true),
                buildTag(text: comic.uploader!),
              ],
            ),
          if (comic.uploadTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Upload Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.uploadTime!)),
              ],
            ),
          if (comic.updateTime != null)
            buildWrap(
              children: [
                buildTag(text: 'Update Time'.tl, isTitle: true),
                buildTag(text: formatTime(comic.updateTime!)),
              ],
            ),
          if (comic.maxPage != null)
            buildWrap(
              children: [
                buildTag(text: 'Pages'.tl, isTitle: true),
                buildTag(text: comic.maxPage.toString()),
              ],
            ),
          const SizedBox(height: 12),
          const Divider(),
        ],
      ),
    );
  }
}

class ComicCollectionCovers extends StatelessWidget {
  const ComicCollectionCovers({super.key, required this.collectionId});

  final String collectionId;

  @override
  Widget build(BuildContext context) {
    final collection = ComicCollectionStore.find(collectionId);
    if (collection == null || collection.members.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    final comics = [
      for (final member in collection.members)
        Comic(
          member.label,
          member.cachedCover,
          member.comicId,
          member.cachedSubtitle.isEmpty ? null : member.cachedSubtitle,
          const ['Collection member'],
          '',
          member.sourceKey,
          null,
          null,
        ),
    ];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: ListTile(
            title: Text('Comics in collection'.tl),
            trailing: Text(comics.length.toString()),
          ),
        ),
        SliverGridComics(
          comics: comics,
          onTap: (comic, heroID) {
            final member = collection.members.firstWhere(
              (item) =>
                  item.sourceKey == comic.sourceKey && item.comicId == comic.id,
            );
            context.to(
              () => ComicPage(
                id: member.comicId,
                sourceKey: member.sourceKey,
                cover: member.cachedCover,
                title: member.label,
                heroID: heroID,
              ),
            );
          },
          badgeBuilder: (comic) => ComicSource.find(comic.sourceKey)?.name,
        ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 12)),
      ],
    );
  }
}
