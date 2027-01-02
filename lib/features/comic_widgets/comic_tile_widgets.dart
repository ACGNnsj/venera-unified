part of 'comic_tile.dart';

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
      final customFile = ComicCoverStore.fileForComic(
        comic.sourceKey,
        comic.id,
      );
      final image = customFile != null
          ? CachedImageProvider(
              'file://${customFile.path}',
              sourceKey: comic.sourceKey,
              cid: comic.id,
              maxWidth: 256,
              maxHeight: 384,
            )
          : _findImageProvider(comic);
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
    // load, and a single comic's custom cover can change while tiles are shown.
    final listenable =
        isComicCollectionSourceKey(comic.sourceKey) &&
            _comicCollectionChanges != null
        ? Listenable.merge([_comicCollectionChanges!, ComicCoverStore.changes])
        : ComicCoverStore.changes;
    Widget child = ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => buildCover(),
    );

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

    void showDetailsMenu(Offset location) {
      ContextMenuRegion.of(context).show(context, location, [
        MenuEntry(
          icon: Icons.chrome_reader_mode_outlined,
          text: 'Details'.tl,
          onClick: () {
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
        ),
      ]);
    }

    child = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (details) => showDetailsMenu(details.globalPosition),
      onLongPressStart: (details) => showDetailsMenu(details.globalPosition),
      child: AnimatedTapRegion(
        borderRadius: 8,
        onTap:
            onTap ??
            () {
              _openComicEntry(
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
      ),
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
