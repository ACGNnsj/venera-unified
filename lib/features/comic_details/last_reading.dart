import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/history_api.dart';
import 'package:venera_unified/foundation/opencc.dart';
import 'package:venera_unified/foundation/translations.dart';

/// The details badge shows the resolved chapter with group-local progress.
/// Resolution stays identity-first ([History.resolveChapter]): a saved
/// chapter id wins over numeric coordinates, and legacy numeric rows are
/// only trusted when they still land in the saved group.
String comicLastReadingText(History history, ComicChapters? chapters) {
  final label = 'Last Reading'.tl;
  final page = 'P${history.page > 0 ? history.page : 1}';
  if (chapters == null || chapters.length == 0) {
    return '$label: $page';
  }
  final legacyNumeric = history.chapterId == null || history.chapterId!.isEmpty;
  if (legacyNumeric &&
      chapters.isGrouped &&
      history.group != null &&
      (history.group! < 1 || history.group! > chapters.groupCount)) {
    return '$label: ${'Chapter unavailable'.tl} - $page';
  }
  final chapter = history.resolveChapter(chapters);
  if (chapter == null) {
    return '$label: ${'Chapter unavailable'.tl} - $page';
  }
  final position = chapters.positionAt(chapter);
  if (legacyNumeric &&
      chapters.isGrouped &&
      history.group != null &&
      position.group != history.group) {
    // A shortened or empty group can spill into the next group when
    // flattened; never borrow a different chapter for a legacy row.
    return '$label: ${'Chapter unavailable'.tl} - $page';
  }
  final groupName = position.group == null
      ? null
      : chapters.groups.elementAt(position.group! - 1);
  final progress = 'Chapter @ep'.tlParams({
    'ep': '${position.chapter}/${position.groupLength}',
  });
  final parts = [
    if (groupName != null && groupName.trim().isNotEmpty) groupName.displayText,
    progress,
    chapters.titles.elementAt(chapter - 1).displayText,
    page,
  ];
  return '$label: ${parts.join(' - ')}';
}
