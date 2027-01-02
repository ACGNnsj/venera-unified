import 'package:venera_unified/foundation/animation_policy.dart';

import 'dart:async';

import 'reader_session_scope.dart';
import 'reader_entry_loader.dart';
import 'preparation_frame.dart';

import 'package:venera_unified/network/request_scope.dart';
import 'package:flutter/material.dart';
import 'package:venera_unified/components/loading.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/history_api.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/features/reader/reader_page.dart';
import 'package:venera_unified/foundation/res.dart';
import 'package:venera_unified/foundation/navigation_admission.dart';

class ReaderWithLoading extends StatefulWidget {
  const ReaderWithLoading({
    super.key,
    required this.id,
    required this.sourceKey,
    this.initialEp,
    this.initialEid,
    this.initialPage,
    this.detailsBuilder,
  });

  final String id;

  final String sourceKey;

  final int? initialEp;

  final String? initialEid;

  final int? initialPage;

  final WidgetBuilder? detailsBuilder;

  @override
  State<ReaderWithLoading> createState() => _ReaderWithLoadingState();
}

class _ReaderWithLoadingState
    extends LoadingState<ReaderWithLoading, ReaderProps> {
  RequestScope? _entryScope;

  final _entryLoader = ReaderEntryLoader(
    resolveComicLoader: (key) {
      final source = ComicSource.find(key);
      // Keep an installed source with a missing capability distinct from a
      // missing source; its original failure must not trigger local fallback.
      return source == null ? null : (id) => source.loadComicInfo!(id);
    },
    findHistory: (id, type) => HistoryManager().find(id, type),
    findLocalComic: (id, type) => LocalManager().find(id, type),
  );

  @override
  void didUpdateWidget(ReaderWithLoading oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.sourceKey != widget.sourceKey) {
      retry();
    }
  }

  @override
  Widget buildFrame(BuildContext context, Widget child) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      // Retire metadata immediately, before the outgoing route's animation
      // finishes, so a late response cannot create a reader on that route.
      if (didPop) _entryScope?.cancel();
    },
    child: Material(
      color: Theme.of(context).colorScheme.surface,
      child: SizedBox.expand(child: child),
    ),
  );

  void _requestBack() {
    if (!NavigationAdmission.allows(context) ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    unawaited(Navigator.of(context).maybePop());
  }

  @override
  Widget buildLoading() => ReaderPreparationFrame(
    onBack: _requestBack,
    child: Center(
      child: SizedBox.square(
        dimension: 32,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          value:
              AnimationPolicy.disabledOf(context) ||
                  readerReducesMotion(widget.id, widget.sourceKey)
              ? .5
              : null,
        ),
      ),
    ),
  );

  @override
  Widget buildError() {
    final details = widget.detailsBuilder;
    return ReaderPreparationFrame(
      onBack: _requestBack,
      child: NetworkError(
        message: error!,
        retry: retry,
        withAppbar: false,
        action: details == null
            ? null
            : TextButton(
                onPressed: () => context.toReplacement(() => details(context)),
                child: Text('Details'.tl),
              ),
      ),
    );
  }

  @override
  Widget buildContent(BuildContext context, ReaderProps data) {
    final start = resolveReaderChapterStart(
      history: data.history,
      initialEp: widget.initialEp,
      initialEid: widget.initialEid,
      chapters: data.chapters,
    );
    if (start.unresolved) {
      final details = widget.detailsBuilder;
      return NetworkError(
        message: historyChapterUnavailableMessage.tl,
        retry: retry,
        action: TextButton(
          onPressed: () {
            if (details != null) {
              context.toReplacement(() => details(context));
            } else {
              context.pop();
            }
          },
          child: Text("Select chapters".tl),
        ),
      );
    }
    return Reader(
      onClosed: ReaderSessionScope.onClosedOf(context),
      type: data.type,
      cid: data.cid,
      name: data.name,
      chapters: data.chapters,
      history: data.history,
      initialChapter: start.chapter,
      initialPage: widget.initialPage ?? data.history.page,
      initialChapterGroup: start.group,
      author: data.author,
      tags: data.tags,
    );
  }

  @override
  Future<Res<ReaderProps>> loadData(RequestScope scope) {
    // LoadingState retries with the same scope after a short delay; keep it
    // reachable so Back during that delay cancels the pending retry.
    _entryScope = scope;
    return _entryLoader.load(
      id: widget.id,
      sourceKey: widget.sourceKey,
      scope: scope,
    );
  }
}
