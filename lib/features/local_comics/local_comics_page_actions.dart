part of 'local_comics_page.dart';

/// Opens the folder containing the comic in the system file explorer
Future<void> openComicFolder(
  BuildContext context,
  LocalComic comic, {
  Future<void> Function(String path)? openDirectory,
}) async {
  if (!context.mounted) return;
  final owner = WindowSelectionTask(context);
  if (!owner.canPresent) return;
  try {
    final folderPath = comic.baseDir;
    await owner.run<void>((operation) async {
      operation.checkActive();
      if (openDirectory != null) {
        await openDirectory(folderPath);
        return;
      }
      if (App.isWindows) {
        await Process.run('explorer', [folderPath]);
      } else if (App.isMacOS) {
        await Process.run('open', [folderPath]);
      } else {
        if (App.isLinux) {
          for (final command in ['xdg-open', 'nautilus', 'dolphin', 'thunar']) {
            operation.checkActive();
            try {
              await Process.run(command, [folderPath]);
              return;
            } catch (_) {
              // Keep the existing fallback order while the original caller lives.
              operation.checkActive();
            }
          }
        }
        operation.checkActive();
        await launchUrlString('file://$folderPath');
      }
    }, reportFailureOnClose: true);
  } on SelectionCancelled {
    // Do not launch fallback applications for a retired caller.
  } catch (e, s) {
    Log.error("Open Folder", "Failed to open comic folder: $e", s);
    if (context.mounted && owner.canPresent) {
      context.showMessage(message: '${"Failed to open folder".tl}: $e');
    }
  }
}

void showDeleteChaptersPopWindow(BuildContext context, LocalComic comic) {
  var chapters = <String>[];

  showPopUpWidget(
    context,
    PopUpWidgetScaffold(
      title: "Delete Chapters".tl,
      body: StatefulBuilder(
        builder: (context, setState) {
          return Column(
            children: [
              Expanded(
                child: ListView.builder(
                  itemCount: comic.downloadedChapters.length,
                  itemBuilder: (context, index) {
                    var id = comic.downloadedChapters[index];
                    var chapter = comic.chapters![id] ?? "Unknown Chapter";
                    return CheckboxListTile(
                      title: Text(chapter),
                      value: chapters.contains(id),
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            chapters.add(id);
                          } else {
                            chapters.remove(id);
                          }
                        });
                      },
                    );
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    FilledButton(
                      onPressed: () async {
                        try {
                          await LocalManager().deleteComicChapters(
                            comic,
                            chapters,
                          );
                          if (context.mounted) context.pop();
                        } catch (error) {
                          if (context.mounted) {
                            context.showMessage(message: error.toString().tl);
                          }
                        }
                      },
                      child: Text("Submit".tl),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    ),
  );
}

String formatChapterIndexRebuildResult(ChapterIndexRebuildResult result) {
  final parts = <String>[
    'Written @count'.tlParams({'count': result.written}),
    if (result.skippedExisting > 0)
      'Skipped @count existing'.tlParams({'count': result.skippedExisting}),
    if (result.skippedNoChapters > 0)
      'No chapters @count'.tlParams({'count': result.skippedNoChapters}),
    if (result.skippedMissingDir > 0)
      'Missing @count'.tlParams({'count': result.skippedMissingDir}),
    if (result.skippedRemoved > 0)
      'Removed @count'.tlParams({'count': result.skippedRemoved}),
    if (result.failed > 0) 'Failed @count'.tlParams({'count': result.failed}),
  ];
  final separator = appLocale.languageCode == 'zh' ? '，' : ', ';
  final body = parts.join(separator);
  return result.canceled ? '${"Canceled".tl}: $body' : body;
}

Future<bool?> showChapterIndexRebuildModeDialog(
  BuildContext context,
  int count,
) {
  var overwrite = false;
  return showDialog<bool>(
    context: context,
    animationStyle: MediaQuery.disableAnimationsOf(context)
        ? AnimationStyle.noAnimation
        : null,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => ContentDialog(
        title: 'Rebuild chapter index'.tl,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'Target: @count comics'.tlParams({'count': count}),
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            RadioGroup<bool>(
              groupValue: overwrite,
              onChanged: (value) {
                setDialogState(() {
                  overwrite = value ?? overwrite;
                });
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  RadioListTile<bool>(
                    title: Text('Fill missing only'.tl),
                    subtitle: Text(
                      'Only create missing venera_chapters.json files'.tl,
                    ),
                    value: false,
                  ),
                  RadioListTile<bool>(
                    title: Text('Overwrite all'.tl),
                    subtitle: Text(
                      'Rewrite venera_chapters.json from database chapter info'
                          .tl,
                    ),
                    value: true,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, overwrite),
            child: Text('Confirm'.tl),
          ),
        ],
      ),
    ),
  );
}

Future<void> rebuildLocalComicChapterIndexes(
  BuildContext context, {
  List<LocalComic>? targetComics,
}) async {
  final manager = LocalManager();
  final comics = deduplicateLocalComics(
    targetComics ?? manager.getComics(LocalSortType.timeDesc),
  );
  if (comics.isEmpty) {
    if (context.mounted) {
      context.showMessage(message: 'No comics to rebuild'.tl);
    }
    return;
  }

  final confirmedOverwrite = await showChapterIndexRebuildModeDialog(
    context,
    comics.length,
  );
  if (confirmedOverwrite == null || !context.mounted) return;

  var canceled = false;
  final loading = showLoadingDialog(
    context,
    withProgress: true,
    message: 'Rebuild chapter index'.tl,
    onCancel: () => canceled = true,
  );
  try {
    final result = await rebuildLocalChapterIndexes(
      comics: comics,
      findCurrent: manager.find,
      resolveBaseDir: (comic) => comic.baseDir,
      overwrite: confirmedOverwrite,
      isCanceled: () => canceled,
      onProgress: (processed, total) {
        if (total > 0) {
          loading.setProgress(processed / total);
          loading.setMessage(
            '${"Rebuild chapter index".tl} ($processed/$total)',
          );
        }
      },
    );
    if (context.mounted) {
      context.showMessage(message: formatChapterIndexRebuildResult(result));
    }
  } catch (error, stack) {
    Log.error('LocalChapterNames', error, stack);
    if (context.mounted) {
      context.showMessage(message: error.toString());
    }
  } finally {
    loading.close();
  }
}

MenuEntry rebuildChapterIndexMenuEntry(
  BuildContext context, {
  List<LocalComic>? targetComics,
  bool Function()? isCurrent,
}) {
  return MenuEntry(
    icon: Icons.playlist_add_check_outlined,
    text: 'Rebuild chapter index'.tl,
    onClick: () {
      if (isCurrent?.call() == false) return;
      rebuildLocalComicChapterIndexes(context, targetComics: targetComics);
    },
  );
}

Widget buildLocalChapterIndexMenuButton(BuildContext context) {
  return MenuButton(entries: [rebuildChapterIndexMenuEntry(context)]);
}

MenuEntry addToCollectionMenuEntry(
  BuildContext context, {
  required List<LocalComic> targetComics,
  required bool Function() isCurrent,
  required VoidCallback onExitSelection,
}) {
  return MenuEntry(
    icon: Icons.library_books_outlined,
    text: 'Add to collection'.tl,
    onClick: () {
      if (!isCurrent()) return;
      onExitSelection();
      showAddToCollectionDialog(context, targetComics);
    },
  );
}

MenuEntry archiveComicsMenuEntry({
  required List<LocalComic> targetComics,
  required bool Function() isCurrent,
  required Future<bool> Function(List<LocalComic>) archive,
  required VoidCallback onExitSelection,
}) {
  return MenuEntry(
    icon: Icons.cloud_upload_outlined,
    text: 'Archive to WebDAV'.tl,
    onClick: () {
      if (!isCurrent()) return;
      archive(targetComics).then((value) {
        if (value && isCurrent()) onExitSelection();
      });
    },
  );
}
