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
