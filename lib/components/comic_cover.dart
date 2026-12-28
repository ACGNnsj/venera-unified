import 'package:flutter/material.dart';
import 'package:venera_unified/foundation/comic_cover.dart';
import 'package:venera_unified/foundation/comic_cover_store.dart';
import 'package:venera_unified/foundation/image_provider/base_image_provider.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';

CachedImageProvider? validatedComicCoverProvider(
  ComicCoverManager? manager,
  ComicCoverIdentity identity,
  ComicCoverSnapshot? snapshot, {
  int? maxWidth,
  int? maxHeight,
}) {
  final key = snapshot?.cacheKey;
  if (manager == null || snapshot == null || key == null) return null;
  return CachedImageProvider(
    snapshot.url,
    sourceKey: identity.sourceKey,
    cid: identity.id,
    cacheKey: key,
    onVersionMissing: () => manager.reportMissingVersion(identity, key),
    maxWidth: maxWidth,
    maxHeight: maxHeight,
  );
}

/// Keeps the caller's image presentation and swaps in a validated cover
/// version once one exists. The lease tracks foreground visibility only;
/// ponytail: no per-viewport intersection scan, add it if offscreen tiles
/// ever become costly to refresh.
class ComicCoverImage extends StatefulWidget {
  const ComicCoverImage({
    super.key,
    required this.sourceKey,
    required this.id,
    required this.url,
    required this.image,
    required this.builder,
    this.manager,
    this.enabled = true,
    this.useListCover = false,
  });

  final String sourceKey;
  final String id;
  final String url;
  final ImageProvider image;
  final Widget Function(ImageProvider) builder;
  final ComicCoverManager? manager;
  final bool enabled;
  final bool useListCover;

  ComicCoverIdentity get identity => ComicCoverIdentity(
    sourceKey,
    id,
    listUrl: useListCover && url.isNotEmpty && !url.startsWith('file://')
        ? url
        : null,
  );

  @override
  State<ComicCoverImage> createState() => _ComicCoverImageState();
}

class _ComicCoverImageState extends State<ComicCoverImage>
    with WidgetsBindingObserver {
  ComicCoverLease? _lease;
  ComicCoverSnapshot? _snapshot;
  bool _foreground = true;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
    ComicCoverStore.changes.addListener(_onCustomCoverChanged);
    _schedule();
  }

  @override
  void didUpdateWidget(ComicCoverImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.identity != widget.identity ||
        oldWidget.manager != widget.manager ||
        oldWidget.enabled != widget.enabled) {
      _release();
      _snapshot = null;
    }
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _schedule();
  }

  void _schedule() {
    if (_scheduled || !mounted) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (mounted) _sync();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _onCustomCoverChanged() {
    if (!mounted) return;
    setState(() {});
    _schedule();
  }

  void _sync() {
    final manager = widget.manager ?? ComicCoverManager.instance;
    if (ComicCoverStore.fileForComic(widget.sourceKey, widget.id) != null ||
        manager == null ||
        manager.isClosed ||
        !widget.enabled ||
        !_foreground ||
        widget.sourceKey == 'local' ||
        widget.sourceKey.startsWith('Unknown:') ||
        widget.url.startsWith('file://')) {
      _release();
      return;
    }
    if (_lease != null) return;
    final lease = manager.acquire(widget.identity, widget.url);
    lease.changes.addListener(_changed);
    _lease = lease;
    _changed();
  }

  void _changed() {
    if (!mounted || _lease == null) return;
    setState(() => _snapshot = _lease!.snapshot);
  }

  void _release() {
    final lease = _lease;
    if (lease == null) return;
    _snapshot = lease.snapshot;
    lease.changes.removeListener(_changed);
    lease.release();
    _lease = null;
  }

  @override
  void dispose() {
    ComicCoverStore.changes.removeListener(_onCustomCoverChanged);
    _release();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _schedule();
    final source = widget.image;
    final maxWidth = source is BaseImageProvider ? source.maxDecodeWidth : null;
    final maxHeight = source is BaseImageProvider
        ? source.maxDecodeHeight
        : null;
    final customFile = ComicCoverStore.fileForComic(
      widget.sourceKey,
      widget.id,
    );
    final ImageProvider image;
    if (customFile != null) {
      image = CachedImageProvider(
        'file://${customFile.path}',
        sourceKey: widget.sourceKey,
        cid: widget.id,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
      );
    } else {
      image =
          validatedComicCoverProvider(
            widget.manager ?? ComicCoverManager.instance,
            widget.identity,
            _snapshot,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
          ) ??
          source;
    }
    return KeyedSubtree(
      key: ValueKey(widget.identity),
      child: widget.builder(image),
    );
  }
}
