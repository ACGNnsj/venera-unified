import 'package:flutter/material.dart';
import 'package:venera_unified/components/loading.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/comic_widgets/comic_widgets.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Displays related comics for a comic detail page.
///
/// Uses [initialComics] with incremental windowing when the source already
/// returned recommendations in `loadInfo`, or lazily invokes
/// [ComicSource.loadRecommendations] once the section enters the scroll cache
/// extent.
class ComicRecommendations extends StatefulWidget {
  const ComicRecommendations({
    super.key,
    required this.source,
    required this.comicId,
    required this.initialComics,
  });

  final ComicSource? source;
  final String comicId;
  final List<Comic>? initialComics;

  @override
  State<ComicRecommendations> createState() => _ComicRecommendationsState();
}

class _ComicRecommendationsState extends State<ComicRecommendations> {
  static const _recommendWindow = 6;

  var _visibleCount = _recommendWindow;
  Object? _request;
  Res<List<Comic>>? _result;

  @override
  void didUpdateWidget(ComicRecommendations oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.comicId != oldWidget.comicId ||
        !identical(widget.source, oldWidget.source) ||
        widget.initialComics != oldWidget.initialComics) {
      _visibleCount = _recommendWindow;
      _request = null;
      _result = null;
    }
  }

  Future<void> _load() async {
    if (!mounted || _request != null || widget.initialComics != null) return;
    final source = widget.source;
    final load = source?.loadRecommendations;
    if (source == null || load == null) return;
    final request = _request = Object();
    if (_result != null) setState(() => _result = null);
    Res<List<Comic>> result;
    try {
      result = await load(widget.comicId);
    } catch (error) {
      result = Res.error(error.toString());
    }
    if (!mounted || !identical(_request, request)) return;
    setState(() {
      _request = null;
      _result = result;
    });
  }

  void _growWindow(int totalLength) {
    if (_visibleCount >= totalLength) return;
    // onLastItemBuild fires mid-build; expand on the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_visibleCount >= totalLength) return;
      setState(() => _visibleCount += _recommendWindow);
    });
  }

  @override
  Widget build(BuildContext context) {
    final comics = widget.initialComics ?? _result?.dataOrNull;
    if (comics == null && widget.source?.loadRecommendations != null) {
      final result = _result;
      if (result?.errorMessage != null) {
        return SliverToBoxAdapter(
          child: ListTile(
            title: Text('Related'.tl),
            trailing: OutlinedButton(
              onPressed: _load,
              child: Text('Retry'.tl),
            ),
          ),
        );
      }
      return SliverLayoutBuilder(
        builder: (context, constraints) {
          if (constraints.remainingCacheExtent > 0 && _request == null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _result == null && _request == null) _load();
            });
          }
          return const SliverListLoadingIndicator();
        },
      );
    }
    if (comics == null || comics.isEmpty) {
      return const SliverPadding(padding: EdgeInsets.zero);
    }
    final visible = comics.take(_visibleCount).toList(growable: false);
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: ListTile(title: Text('Related'.tl))),
        SliverGridComics(
          comics: visible,
          onLastItemBuild: _visibleCount < comics.length
              ? () => _growWindow(comics.length)
              : null,
        ),
      ],
    );
  }
}
