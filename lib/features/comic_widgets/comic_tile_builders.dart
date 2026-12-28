part of 'comic_tile.dart';

extension _ComicTileBuilders on ComicTile {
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
      'gallery' => _buildGalleryMode(context, state),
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
    final progressInDescription = type == 'gallery'
        ? galleryProgress != null
        : state.descriptionOverride != null;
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

  Widget _buildImageInner({
    ImageProvider? image,
    void Function(Object, StackTrace?)? onError,
  }) {
    Widget renderCover(ImageProvider provider, String url) {
      // Decode the cover at the tile's own size: a full-resolution bitmap
      // per tile wastes memory, and the badges on top repaint on scroll.
      return ComicCoverImage(
        sourceKey: comic.sourceKey,
        id: comic.id,
        url: url,
        image: provider,
        enabled:
            comic.sourceKey != 'local' &&
            url.isNotEmpty &&
            !url.startsWith('file://'),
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

    final provider = image ?? _findImageProvider(comic);
    if (provider != null) {
      return renderCover(provider, comic.cover);
    }
    return ListenableBuilder(
      listenable: ComicCoverStore.changes,
      builder: (context, _) {
        final customFile = ComicCoverStore.fileForComic(
          comic.sourceKey,
          comic.id,
        );
        if (customFile == null) {
          return const SizedBox();
        }
        final fileUrl = 'file://${customFile.path}';
        return renderCover(
          CachedImageProvider(
            fileUrl,
            sourceKey: comic.sourceKey,
            cid: comic.id,
          ),
          fileUrl,
        );
      },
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
                final tagHeight =
                    (MediaQuery.textScalerOf(context).scale(12) * 1.4 + 4)
                        .clamp(21.0, double.infinity);
                final rowStride = tagHeight + 3;
                if (constraints.maxHeight < tagHeight) {
                  return Container();
                }
                int cnt = ((constraints.maxHeight - tagHeight) ~/ rowStride)
                    .toInt();
                return Container(
                  clipBehavior: Clip.antiAlias,
                  height: tagHeight + cnt * rowStride,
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
                          height: tagHeight,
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
