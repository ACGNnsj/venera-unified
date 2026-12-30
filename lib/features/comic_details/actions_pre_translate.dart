part of 'actions.dart';

extension ComicPagePreTranslateActions on ComicPageActions {
  void preTranslate({bool retranslate = false}) {
    if (!ImageTranslationService.isEnabledForComic(comic.id, comic.sourceKey)) {
      context.showMessage(
        message: 'Enable AI translation in the reader for this comic first'.tl,
      );
      return;
    }
    if (!ImageTranslationService.isReadyForComic(comic.id, comic.sourceKey)) {
      context.showMessage(message: 'Configure AI translation first'.tl);
      return;
    }

    final entries = <(String, String)>[];
    List<(String, List<int>)>? groups;
    final chapters = comic.chapters;
    if (chapters == null) {
      entries.add(('0', comic.title));
    } else if (chapters.isGrouped) {
      groups = [];
      var index = 1;
      for (final groupName in chapters.groups) {
        final indices = <int>[];
        for (final entry in chapters.getGroup(groupName).entries) {
          indices.add(entries.length);
          entries.add((
            entry.key,
            entry.value.isEmpty ? 'E$index' : entry.value,
          ));
          index++;
        }
        groups.add((groupName, indices));
      }
    } else {
      var index = 1;
      for (final entry in chapters.allChapters.entries) {
        entries.add((entry.key, entry.value.isEmpty ? 'E$index' : entry.value));
        index++;
      }
    }

    PreTranslationTask? startJob(List<int> selected) {
      if (selected.isEmpty) return null;
      final picked = [
        for (final i in selected)
          PreTranslationChapter(eid: entries[i].$1, title: entries[i].$2),
      ];
      final existing = PreTranslationTaskManager.instance.runningTaskFor(
        comic.id,
        comic.sourceKey,
      );
      if (existing != null) {
        context.showMessage(
          message: 'A pre-translation task is already running'.tl,
        );
        return null;
      }
      final task = PreTranslationTaskManager.instance.start(
        cid: comic.id,
        sourceKey: comic.sourceKey,
        comicType: comic.comicType,
        title: comic.title,
        cover: comic.cover,
        chapters: picked,
      );
      context.showMessage(
        message: task == null
            ? 'Configure AI translation first'.tl
            : 'Pre-translation started'.tl,
      );
      return task;
    }

    if (chapters == null) {
      showConfirmDialog(
        context: context,
        title: 'Start pre-translation?'.tl,
        content: 'Pages are translated in the background. If your configured AI endpoint is paid this may cost money; the offline engine is free.'
            .tl,
        onConfirm: () {
          startJob([0]);
        },
      );
      return;
    }

    context.to(
      () => SelectPreTranslateChapterPage(
        cid: comic.id,
        sourceKey: comic.sourceKey,
        title: comic.title,
        entries: entries,
        groups: groups,
        finishSelect: startJob,
      ),
    );
  }

  void reTranslate() {
    showConfirmDialog(
      context: context,
      title: 'Re-translate this comic?'.tl,
      content: 'This clears translations for the selected languages and text scope, keeps the glossary, and lets you translate again.'
          .tl,
      onConfirm: () async {
        final manager = PreTranslationTaskManager.instance;
        final comicKey = '${comic.id}@${comic.sourceKey}';
        for (final task in manager.currentTasks.toList()) {
          if (task.comicKey == comicKey) {
            manager.cancel(task.id);
          }
        }
        await ImageTranslationService.instance.retranslate(
          comic.id,
          comic.sourceKey,
          clearGlossary: false,
        );
        manager.resetComicStatus(comic.id, comic.sourceKey);
        if (!context.mounted) return;
        context.showMessage(message: 'Translation results cleared'.tl);
        if (ImageTranslationService.isReadyForComic(
          comic.id,
          comic.sourceKey,
        )) {
          preTranslate(retranslate: true);
        }
      },
    );
  }

  void showTranslationMenu() {
    if (!ImageTranslationService.isEnabledForComic(comic.id, comic.sourceKey)) {
      context.showMessage(
        message: 'Enable AI translation in the reader for this comic first'.tl,
      );
      return;
    }
    contextMenus.show(
      context,
      Offset(context.width - 16, context.padding.top),
      [
        MenuEntry(
          icon: Icons.translate_rounded,
          text: 'Pre-translate'.tl,
          onClick: preTranslate,
        ),
        MenuEntry(
          icon: Icons.refresh_rounded,
          text: 'Re-translate'.tl,
          onClick: reTranslate,
        ),
      ],
    );
  }
}
