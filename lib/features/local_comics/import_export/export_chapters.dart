import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/log.dart';

import '../local_chapter_storage.dart';
import '../local_comic_model.dart';

/// Chapter ids to export, in the comic's own chapter order.
///
/// `downloadedChapters` is ordered by completion and can be stale: a chapter
/// may still be marked downloaded after its directory is gone. Missing
/// directories are logged and skipped; when nothing is left on disk this
/// throws instead of producing an empty or half-written archive.
List<String> availableExportChapters(
  LocalComic comic, {
  required String baseDir,
  required String format,
}) {
  final chapters = comic.chapters!;
  final downloaded = comic.downloadedChapters.toSet();
  final available = <String>[];
  final missing = <String>[];
  final seen = <String>{};
  for (final id in chapters.ids) {
    if (!downloaded.contains(id) || !seen.add(id)) continue;
    final directory = Directory(
      FilePath.join(baseDir, localChapterDirectoryName(id)),
    );
    if (directory.existsSync()) {
      available.add(id);
    } else {
      missing.add(id);
    }
  }
  if (available.isEmpty) {
    throw StateError(
      'No downloadable chapters found on disk for "${comic.title}". '
      'Please delete and re-download the comic.',
    );
  }
  if (missing.isNotEmpty) {
    final titles = missing.map((id) => chapters[id] ?? id);
    Log.warning(
      format,
      'Skipped missing chapters for "${comic.title}": ${titles.join(', ')}',
    );
  }
  return available;
}
