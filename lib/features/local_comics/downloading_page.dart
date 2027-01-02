import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/button.dart';
import 'package:venera_unified/components/menu.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/components/pop_up_widget.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_provider/cached_image.dart';
import 'package:venera_unified/features/local_comics/download_task.dart';
import 'package:venera_unified/features/local_comics/images_download_task.dart';
import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'package:venera_unified/routing/local_reading.dart';

class DownloadingPage extends StatefulWidget {
  const DownloadingPage({super.key});

  @override
  State<DownloadingPage> createState() => _DownloadingPageState();
}

class _DownloadingPageState extends State<DownloadingPage> {
  DownloadTask? firstTask;

  late final LocalManager manager = LocalManager();

  bool multiSelectMode = false;

  final Set<DownloadTask> selected = {};

  @override
  void initState() {
    super.initState();
    manager.addListener(update);
    _syncFirstTask();
  }

  @override
  void dispose() {
    manager.removeListener(update);
    firstTask?.removeListener(update);
    super.dispose();
  }

  void _syncFirstTask() {
    final currentFirstTask = manager.currentDownloadingTask;
    if (!identical(currentFirstTask, firstTask)) {
      firstTask?.removeListener(update);
      firstTask = currentFirstTask;
      firstTask?.addListener(update);
    }
  }

  void update() {
    _syncFirstTask();
    if (mounted) {
      setState(_reconcileSelection);
    }
  }

  void _reconcileSelection() {
    final tasks = manager.downloadingTasks.toSet();
    selected.removeWhere((task) => !tasks.contains(task));
    if (selected.isEmpty) multiSelectMode = false;
  }

  void _exitSelection() {
    setState(() {
      multiSelectMode = false;
      selected.clear();
    });
  }

  void _toggleSelection(DownloadTask task) {
    setState(() {
      if (!selected.remove(task)) selected.add(task);
      if (selected.isEmpty) multiSelectMode = false;
    });
  }

  void _selectAll() {
    setState(() {
      selected
        ..clear()
        ..addAll(manager.downloadingTasks);
    });
  }

  void _invertSelection() {
    setState(() {
      final remaining = {
        for (final task in manager.downloadingTasks)
          if (!selected.contains(task)) task,
      };
      selected
        ..clear()
        ..addAll(remaining);
      if (selected.isEmpty) multiSelectMode = false;
    });
  }

  void _pauseSelected() {
    for (final task in selected) {
      manager.pauseDownload(task);
    }
  }

  void _cancelSelected() {
    final count = selected.length;
    if (count == 0) return;
    showConfirmDialog(
      context: context,
      title: "Cancel".tl,
      content: "Cancel @c downloads?".tlParams({"c": count}),
      btnColor: context.colorScheme.error,
      onConfirm: () {
        final tasks = List<DownloadTask>.of(selected);
        for (final task in tasks) {
          manager.cancelDownload(task);
        }
        _exitSelection();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !multiSelectMode,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && multiSelectMode) _exitSelection();
      },
      child: PopUpWidgetScaffold(
        title: "",
        onBack: multiSelectMode ? _exitSelection : null,
        tailing: multiSelectMode
            ? [
                IconButton(
                  icon: const Icon(Icons.select_all),
                  tooltip: "Select All".tl,
                  onPressed: _selectAll,
                ),
                if (context.width >= changePoint)
                  IconButton(
                    icon: const Icon(Icons.deselect),
                    tooltip: "Deselect".tl,
                    onPressed: _exitSelection,
                  ),
                if (context.width >= changePoint)
                  IconButton(
                    icon: const Icon(Icons.flip),
                    tooltip: "Invert Selection".tl,
                    onPressed: _invertSelection,
                  ),
                IconButton(
                  icon: const Icon(Icons.pause),
                  tooltip: "Pause".tl,
                  // Queued tasks are already paused; only the running head
                  // can actually be stopped.
                  onPressed: selected.contains(manager.currentDownloadingTask)
                      ? _pauseSelected
                      : null,
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  tooltip: "Cancel".tl,
                  onPressed: selected.isEmpty ? null : _cancelSelected,
                ),
                if (context.width < changePoint)
                  MenuButton(
                    menuIdentity: 'downloading-multi-select',
                    entries: [
                      MenuEntry(
                        icon: Icons.flip,
                        text: "Invert Selection".tl,
                        onClick: _invertSelection,
                      ),
                      MenuEntry(
                        icon: Icons.deselect,
                        text: "Deselect".tl,
                        onClick: _exitSelection,
                      ),
                    ],
                  ),
              ]
            : null,
        body: ListView.builder(
          itemCount: manager.downloadingTasks.length + 1,
          itemBuilder: (BuildContext context, int i) {
            if (i == 0) {
              return buildTop();
            }
            final task = manager.downloadingTasks[i - 1];

            return _DownloadTaskTile(
              key: ValueKey(task),
              task: task,
              manager: manager,
              selectionMode: multiSelectMode,
              selected: selected.contains(task),
              onTap: multiSelectMode ? () => _toggleSelection(task) : null,
              onLongPress: () {
                setState(() {
                  multiSelectMode = true;
                  selected.add(task);
                });
              },
            );
          },
        ),
      ),
    );
  }

  Widget buildTop() {
    if (multiSelectMode) {
      return Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: context.colorScheme.outlineVariant,
              width: 0.6,
            ),
          ),
        ),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            "Selected @c items".tlParams({"c": selected.length}),
            style: ts.s18.bold,
          ),
        ),
      );
    }
    var first = manager.currentDownloadingTask;
    final speed = first?.speed ?? 0;
    final resumePending = manager.isDownloadResumePending;
    return Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: context.colorScheme.outlineVariant,
            width: 0.6,
          ),
        ),
      ),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 8,
        children: [
          if (first == null && manager.downloadingTasks.isNotEmpty)
            Text('Waiting for missing pages'.tl, style: ts.s18.bold)
          else if (first?.isError == true)
            Text("Error".tl, style: ts.s18.bold)
          else if (first?.isPaused == true && !resumePending)
            Text("Paused".tl, style: ts.s18.bold)
          else
            Text("${bytesToReadableString(speed)}/s", style: ts.s18.bold),
          if (!resumePending &&
              (first?.isPaused == true || first?.isError == true))
            OutlinedButton(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_arrow, size: 18),
                  const SizedBox(width: 4),
                  Text("Start".tl),
                ],
              ),
              onPressed: () {
                manager.resumeDownload(first!);
              },
            )
          else if (first != null)
            OutlinedButton(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.pause, size: 18),
                  const SizedBox(width: 4),
                  Text("Pause".tl),
                ],
              ),
              onPressed: () {
                manager.pauseDownload(first);
              },
            ),
        ],
      ),
    );
  }
}

class _DownloadTaskTile extends StatefulWidget {
  const _DownloadTaskTile({
    required this.task,
    required this.manager,
    this.selectionMode = false,
    this.selected = false,
    this.onTap,
    this.onLongPress,
    super.key,
  });

  final DownloadTask task;
  final LocalManager manager;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<_DownloadTaskTile> createState() => _DownloadTaskTileState();
}

class _DownloadTaskTileState extends State<_DownloadTaskTile> {
  late DownloadTask task;

  @override
  void initState() {
    task = widget.task;
    task.addListener(update);
    super.initState();
  }

  @override
  void dispose() {
    task.removeListener(update);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _DownloadTaskTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.task, widget.task)) {
      task.removeListener(update);
      task = widget.task;
      task.addListener(update);
    }
  }

  void update() {
    setState(() {});
  }

  void _showErrorDetails() {
    final message = widget.task.message;
    showDialog<void>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (context) => AlertDialog(
        title: Text(
          widget.task.isAwaitingMissingPages
              ? 'Missing page details'.tl
              : 'Download error'.tl,
        ),
        scrollable: true,
        content: SelectableText(message),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: message)),
            child: Text('Copy'.tl),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('Close'.tl),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      child: Container(
        color: widget.selected
            ? context.colorScheme.primary.withValues(alpha: 0.12)
            : null,
        height:
            136 *
            (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
              1.0,
              double.infinity,
            ),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        child: Row(
          children: [
            if (widget.selectionMode)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Icon(
                  widget.selected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: widget.selected ? context.colorScheme.primary : null,
                ),
              ),
            Container(
              width: 82,
              height: double.infinity,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: context.colorScheme.primaryContainer,
              ),
              clipBehavior: Clip.antiAlias,
              child: widget.task.cover == null
                  ? null
                  : Image(
                      image: CachedImageProvider(
                        widget.task.cover!,
                        maxWidth: 256,
                      ),
                      filterQuality: FilterQuality.medium,
                      fit: BoxFit.cover,
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          widget.task.title,
                          style: Theme.of(context).textTheme.bodyMedium,
                          maxLines: 2,
                        ),
                      ),
                      if (!widget.selectionMode)
                        MenuButton(
                          entries: [
                            if (widget.task.isAwaitingMissingPages) ...[
                              MenuEntry(
                                icon: Icons.menu_book_outlined,
                                text: 'Read downloaded pages'.tl,
                                onClick: () {
                                  final comic = widget.manager.find(
                                    widget.task.id,
                                    widget.task.comicType,
                                  );
                                  if (comic != null) openLocalComic(comic);
                                },
                              ),
                              MenuEntry(
                                icon: Icons.refresh,
                                text: 'Retry missing pages'.tl,
                                onClick: () => widget.manager.retryMissingPages(
                                  widget.task,
                                ),
                              ),
                            ],
                            if (widget.task case ImagesDownloadTask imageTask)
                              MenuEntry(
                                icon: imageTask.skipUnavailableImages
                                    ? Icons.check_box
                                    : Icons.check_box_outline_blank,
                                text: 'Continue past unavailable images'.tl,
                                onClick: () async {
                                  try {
                                    await imageTask.updateSkipUnavailableImages(
                                      !imageTask.skipUnavailableImages,
                                    );
                                  } catch (error) {
                                    if (context.mounted) {
                                      showDialog<void>(
                                        context: context,
                                        animationStyle:
                                            MediaQuery.disableAnimationsOf(
                                              context,
                                            )
                                            ? AnimationStyle.noAnimation
                                            : null,
                                        builder: (_) => AlertDialog(
                                          content: Text(error.toString()),
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                            if (widget.task.isError ||
                                widget.task.isAwaitingMissingPages)
                              MenuEntry(
                                icon: Icons.error_outline,
                                text: widget.task.isAwaitingMissingPages
                                    ? 'Missing page details'.tl
                                    : 'Error details'.tl,
                                onClick: _showErrorDetails,
                              ),
                            MenuEntry(
                              icon: Icons.close,
                              text: widget.task.isAwaitingMissingPages
                                  ? 'Remove task and keep local pages'.tl
                                  : "Cancel".tl,
                              onClick: () {
                                widget.manager.cancelDownload(widget.task);
                              },
                            ),
                            if (!widget.task.isAwaitingMissingPages)
                              MenuEntry(
                                icon: Icons.vertical_align_top,
                                text: "Move To First".tl,
                                onClick: () {
                                  widget.manager.moveToFirst(widget.task);
                                },
                              ),
                          ],
                        ),
                    ],
                  ),
                  const Spacer(),
                  if (!widget.task.isPaused ||
                      widget.task.isError ||
                      widget.task.isAwaitingMissingPages)
                    Text(widget.task.message, style: ts.s12, maxLines: 3),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: widget.task.progress),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
