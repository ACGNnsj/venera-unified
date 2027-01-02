import 'package:flutter/material.dart';
import 'package:sliver_tools/sliver_tools.dart';
import 'package:venera_unified/components/gesture.dart';
import 'package:venera_unified/components/image.dart';
import 'package:venera_unified/components/loading.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_provider/reader_image.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Maximum number of first-chapter pages rendered by the fallback preview.
const int comicFallbackPreviewPageLimit = 10;

/// Preview built from the first chapter when a comic has no thumbnails.
class ComicFallbackPreview {
  const ComicFallbackPreview({
    required this.chapterId,
    required this.chapterIndex,
    required this.pages,
  });

  /// Source id of the previewed chapter.
  final String chapterId;

  /// One-based chapter number of the previewed chapter.
  final int chapterIndex;

  /// Page image keys, capped at [comicFallbackPreviewPageLimit].
  final List<String> pages;

  /// Page count plus the trailing "view more" card.
  int get itemCount => pages.length + 1;
}

/// Resolve the fallback preview of a comic without thumbnails.
///
/// Returns null when the comic has no chapter, when the first chapter cannot
/// be determined, or when that chapter has no page to preview.
ComicFallbackPreview? resolveComicFallbackPreview(
  ComicChapters? chapters,
  List<String> pageImages,
) {
  if (chapters == null || chapters.length == 0) return null;
  if (pageImages.isEmpty) return null;
  final first = chapters.positionAt(1);
  return ComicFallbackPreview(
    chapterId: first.id,
    chapterIndex: first.index,
    pages: pageImages.take(comicFallbackPreviewPageLimit).toList(),
  );
}

/// Preview of the first chapter, shown when the source has no thumbnails.
class ComicFallbackPreviewWidget extends StatefulWidget {
  const ComicFallbackPreviewWidget({
    super.key,
    required this.comicId,
    required this.sourceKey,
    required this.chapters,
    required this.chapterId,
    required this.loadPages,
    required this.readPage,
    required this.readChapter,
  });

  final String comicId;

  final String sourceKey;

  final ComicChapters chapters;

  final String chapterId;

  final Future<Res<List<String>>> Function(String comicId, String? chapterId)
  loadPages;

  final void Function(int page) readPage;

  final VoidCallback readChapter;

  @override
  State<ComicFallbackPreviewWidget> createState() =>
      _ComicFallbackPreviewWidgetState();
}

class _ComicFallbackPreviewWidgetState
    extends State<ComicFallbackPreviewWidget> {
  ComicFallbackPreview? _preview;

  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await widget.loadPages(widget.comicId, widget.chapterId);
      if (!mounted) return;
      final preview = res.error
          ? null
          : resolveComicFallbackPreview(widget.chapters, res.data);
      setState(() {
        _preview = preview;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    if (preview == null) {
      if (!_loading) return const SliverPadding(padding: EdgeInsets.zero);
      return MultiSliver(children: const [SliverListLoadingIndicator()]);
    }
    return MultiSliver(
      children: [
        SliverToBoxAdapter(child: ListTile(title: Text("Preview".tl))),
        SliverGrid(
          delegate: SliverChildBuilderDelegate((context, index) {
            if (index == preview.pages.length) return _buildMoreCard(context);
            return _buildPage(context, preview, index);
          }, childCount: preview.itemCount),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 200,
            childAspectRatio: 0.68,
          ),
        ),
      ],
    );
  }

  Widget _buildPage(
    BuildContext context,
    ComicFallbackPreview preview,
    int index,
  ) {
    final page = preview.pages[index];
    return Padding(
      padding: context.width < changePoint
          ? const EdgeInsets.all(4)
          : const EdgeInsets.all(8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Expanded(
            child: ClickInkWell(
              onTap: () => widget.readPage(index + 1),
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              child: Container(
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                ),
                width: double.infinity,
                height: double.infinity,
                clipBehavior: Clip.antiAlias,
                child: AnimatedImage(
                  image: ReaderImageProvider(
                    page,
                    widget.sourceKey,
                    widget.comicId,
                    widget.chapterId,
                    index + 1,
                    upscaleEnabled: ReaderImageProvider.currentUpscaleEnabled,
                  ),
                  fit: BoxFit.contain,
                  width: double.infinity,
                  height: double.infinity,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text((index + 1).toString()),
        ],
      ),
    );
  }

  Widget _buildMoreCard(BuildContext context) {
    return Padding(
      padding: context.width < changePoint
          ? const EdgeInsets.all(4)
          : const EdgeInsets.all(8),
      child: ClickInkWell(
        onTap: widget.readChapter,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          width: double.infinity,
          height: double.infinity,
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.auto_stories),
              const SizedBox(height: 8),
              Text("View More".tl, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
