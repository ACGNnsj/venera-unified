import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as path_utils;
import 'package:venera_saf/venera_saf.dart';
import 'package:venera_unified/features/comic_storage/comic_storage.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/log.dart';

import 'local_comic_model.dart';

/// Persisted mapping from chapter directory names to display titles.
const localChapterMapFileName = 'venera_chapters.json';

const _maxChapterMapBytes = 2 * 1024 * 1024;

final Map<String, Future<void>> _chapterMapWriteTails = {};

String _chapterMapKey(String baseDir) => baseDir.startsWith('android://')
    ? baseDir
    : path_utils.canonicalize(baseDir);

Future<T> _runChapterMapTask<T>(String baseDir, Future<T> Function() action) {
  final key = _chapterMapKey(baseDir);
  final previous = _chapterMapWriteTails[key] ?? Future<void>.value();
  final next = previous.catchError((Object _) {}).then((_) => action());
  final tail = next.then((_) {}, onError: (Object _) {});
  _chapterMapWriteTails[key] = tail;
  return next.whenComplete(() {
    if (identical(_chapterMapWriteTails[key], tail)) {
      _chapterMapWriteTails.remove(key);
    }
  });
}

enum ChapterIndexWriteStatus {
  written,
  skippedExisting,
  skippedNoChapters,
  skippedMissingDir,
  skippedRemoved,
  failed,
}

class ChapterIndexRebuildResult {
  const ChapterIndexRebuildResult({
    this.written = 0,
    this.skippedExisting = 0,
    this.skippedNoChapters = 0,
    this.skippedMissingDir = 0,
    this.skippedRemoved = 0,
    this.failed = 0,
    this.canceled = false,
  });

  final int written;
  final int skippedExisting;
  final int skippedNoChapters;
  final int skippedMissingDir;
  final int skippedRemoved;
  final int failed;
  final bool canceled;

  int get totalProcessed =>
      written +
      skippedExisting +
      skippedNoChapters +
      skippedMissingDir +
      skippedRemoved +
      failed;
}

/// Existing chapter-to-directory mapping. Keep this stable for downloaded books.
String localChapterDirectoryName(String name) {
  final builder = StringBuffer();
  for (var i = 0; i < name.length; i++) {
    final char = name[i];
    builder.write('/\\:*?"<>|'.contains(char) ? '_' : char);
  }
  return builder.toString();
}

/// Only remove directories that are not shared with retained chapters. Treat
/// case and trailing dots/spaces conservatively for case-insensitive filesystems.
/// Empty/dot paths never designate a deletable chapter directory.
List<String> localChapterDirectoriesToDelete({
  required Iterable<String> removed,
  required Iterable<String> retained,
}) {
  String key(String name) =>
      name.replaceFirst(RegExp(r'[. ]+$'), '').toLowerCase();
  final protected = retained.map(localChapterDirectoryName).map(key).toSet();
  final selected = <String>{};
  final directories = <String>[];
  for (final chapter in removed) {
    final directory = localChapterDirectoryName(chapter);
    final identity = key(directory);
    if (identity.isEmpty ||
        protected.contains(identity) ||
        !selected.add(identity)) {
      continue;
    }
    directories.add(directory);
  }
  return directories;
}

/// Deduplicates local comics by `(id, comicType.value)` while preserving order.
List<LocalComic> deduplicateLocalComics(Iterable<LocalComic> source) {
  final seen = <(String, int)>{};
  final result = <LocalComic>[];
  for (final comic in source) {
    if (seen.add((comic.id, comic.comicType.value))) {
      result.add(comic);
    }
  }
  return result;
}

/// Builds an ordered `{dirName: displayTitle}` map for downloaded chapters.
Map<String, String> buildLocalChapterNameMap(LocalComic comic) {
  final chapters = comic.chapters;
  if (chapters == null || comic.downloadedChapters.isEmpty) {
    return const {};
  }
  final downloaded = comic.downloadedChapters.toSet();
  final all = chapters.allChapters;
  final result = <String, String>{};
  for (final id in chapters.ids) {
    if (!downloaded.contains(id)) continue;
    final dirName = localChapterDirectoryName(id).trim();
    if (dirName.isEmpty) continue;
    final title = (all[id] ?? id).trim();
    result[dirName] = title.isEmpty ? dirName : title;
  }
  for (final id in comic.downloadedChapters) {
    final dirName = localChapterDirectoryName(id).trim();
    if (dirName.isEmpty || result.containsKey(dirName)) continue;
    final title = (all[id] ?? id).trim();
    result[dirName] = title.isEmpty ? dirName : title;
  }
  return result;
}

Future<Map<String, String>> _buildLocalChapterNameMapForDir(
  LocalComic comic,
  String baseDir,
) async {
  final raw = buildLocalChapterNameMap(comic);
  if (raw.isEmpty || comic.comicType != ComicType.local) {
    return raw;
  }
  final chapters = comic.chapters;
  if (chapters == null) return raw;
  final downloaded = comic.downloadedChapters.toSet();
  final all = chapters.allChapters;
  final orderedIds = <String>[
    for (final id in chapters.ids)
      if (downloaded.contains(id)) id,
    for (final id in comic.downloadedChapters)
      if (!chapters.ids.contains(id)) id,
  ];
  final result = <String, String>{};
  for (final id in orderedIds) {
    final trimmed = id.trim();
    if (trimmed.isEmpty) continue;
    final sanitized = localChapterDirectoryName(id).trim();
    if (sanitized.isEmpty) continue;
    var key = sanitized;
    if (trimmed != sanitized &&
        !trimmed.contains('/') &&
        !trimmed.contains('\\')) {
      try {
        if (await Directory(FilePath.join(baseDir, trimmed)).exists()) {
          key = trimmed;
        }
      } catch (_) {}
    }
    if (result.containsKey(key)) continue;
    final title = (all[id] ?? id).trim();
    result[key] = title.isEmpty ? key : title;
  }
  return result;
}

Future<ChapterIndexWriteStatus> _writeLocalChapterNamesChecked(
  LocalComic comic, {
  required String baseDir,
  required bool overwrite,
}) async {
  if (buildLocalChapterNameMap(comic).isEmpty) {
    return ChapterIndexWriteStatus.skippedNoChapters;
  }
  Directory? dir;
  try {
    dir = Directory(baseDir);
    if (!await dir.exists()) {
      return ChapterIndexWriteStatus.skippedMissingDir;
    }
    final mapping = await _buildLocalChapterNameMapForDir(comic, baseDir);
    final targetPath = FilePath.join(baseDir, localChapterMapFileName);
    final targetFile = File(targetPath);
    if (!overwrite && await targetFile.exists()) {
      return ChapterIndexWriteStatus.skippedExisting;
    }
    final content = const JsonEncoder.withIndent('  ').convert(mapping);
    if (dir is AndroidDirectory) {
      await targetFile.writeAsString(content);
      return ChapterIndexWriteStatus.written;
    }
    final tempPath = '$targetPath.tmp';
    final tempFile = File(tempPath);
    await tempFile.writeAsString(content);
    try {
      await tempFile.rename(targetPath);
    } catch (_) {
      await targetFile.writeAsString(content);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
    return ChapterIndexWriteStatus.written;
  } catch (error, stack) {
    if (error is FileSystemException && dir != null) {
      try {
        if (!await dir.exists()) {
          return ChapterIndexWriteStatus.skippedMissingDir;
        }
      } catch (existsError) {
        Log.warning(
          'LocalChapterNames',
          'Failed to recheck directory existence for $baseDir: $existsError',
        );
      }
    }
    Log.error('LocalChapterNames', error, stack);
    return ChapterIndexWriteStatus.failed;
  }
}

/// Persists [localChapterMapFileName] inside [baseDir] for [comic].
/// Deletes the file if no downloaded chapters remain.
Future<void> writeLocalChapterNames(
  LocalComic comic, {
  required String baseDir,
}) {
  return _runChapterMapTask(baseDir, () async {
    final mapping = buildLocalChapterNameMap(comic);
    if (mapping.isEmpty) {
      await _deleteLocalChapterNamesUnlocked(baseDir);
      return;
    }
    await _writeLocalChapterNamesChecked(
      comic,
      baseDir: baseDir,
      overwrite: true,
    );
  });
}

Future<void> _deleteLocalChapterNamesUnlocked(String baseDir) async {
  try {
    final file = File(FilePath.join(baseDir, localChapterMapFileName));
    if (await file.exists()) {
      await file.delete();
    }
  } catch (error, stack) {
    Log.error('LocalChapterNames', error, stack);
  }
}

/// Removes [localChapterMapFileName] from [baseDir] if present.
Future<void> deleteLocalChapterNames(String baseDir) {
  return _runChapterMapTask(
    baseDir,
    () => _deleteLocalChapterNamesUnlocked(baseDir),
  );
}

/// Rebuilds [localChapterMapFileName] for [comics] with per-directory
/// serialization, cooperative frame yielding, progress throttling, and
/// cancellation support. Never deletes existing chapter map files when a comic
/// has no database chapters.
Future<ChapterIndexRebuildResult> rebuildLocalChapterIndexes({
  required Iterable<LocalComic> comics,
  required LocalComic? Function(String id, ComicType type) findCurrent,
  required String Function(LocalComic comic) resolveBaseDir,
  bool overwrite = false,
  bool Function()? isCanceled,
  void Function(int processed, int total)? onProgress,
}) async {
  if (isCanceled?.call() == true) {
    return const ChapterIndexRebuildResult(canceled: true);
  }
  final targets = deduplicateLocalComics(comics);
  final total = targets.length;
  onProgress?.call(0, total);

  var written = 0;
  var skippedExisting = 0;
  var skippedNoChapters = 0;
  var skippedMissingDir = 0;
  var skippedRemoved = 0;
  var failed = 0;
  final frameWatch = Stopwatch()..start();
  final progressWatch = Stopwatch()..start();

  Future<void> yieldFrameIfNeeded() async {
    if (frameWatch.elapsedMilliseconds >= 8) {
      await Future<void>.delayed(Duration.zero);
      frameWatch.reset();
    }
  }

  for (var i = 0; i < total; i++) {
    if (isCanceled?.call() == true) {
      return ChapterIndexRebuildResult(
        written: written,
        skippedExisting: skippedExisting,
        skippedNoChapters: skippedNoChapters,
        skippedMissingDir: skippedMissingDir,
        skippedRemoved: skippedRemoved,
        failed: failed,
        canceled: true,
      );
    }

    final snapshot = targets[i];
    final snapshotBaseDir = resolveBaseDir(snapshot);
    final status = await _runChapterMapTask(snapshotBaseDir, () async {
      final current = findCurrent(snapshot.id, snapshot.comicType);
      if (current == null) {
        return ChapterIndexWriteStatus.skippedRemoved;
      }
      final currentBaseDir = resolveBaseDir(current);
      if (_chapterMapKey(currentBaseDir) != _chapterMapKey(snapshotBaseDir)) {
        return _runChapterMapTask(currentBaseDir, () async {
          final latest = findCurrent(snapshot.id, snapshot.comicType);
          if (latest == null) {
            return ChapterIndexWriteStatus.skippedRemoved;
          }
          return _writeLocalChapterNamesChecked(
            latest,
            baseDir: resolveBaseDir(latest),
            overwrite: overwrite,
          );
        });
      }
      return _writeLocalChapterNamesChecked(
        current,
        baseDir: currentBaseDir,
        overwrite: overwrite,
      );
    });

    switch (status) {
      case ChapterIndexWriteStatus.written:
        written++;
      case ChapterIndexWriteStatus.skippedExisting:
        skippedExisting++;
      case ChapterIndexWriteStatus.skippedNoChapters:
        skippedNoChapters++;
      case ChapterIndexWriteStatus.skippedMissingDir:
        skippedMissingDir++;
      case ChapterIndexWriteStatus.skippedRemoved:
        skippedRemoved++;
      case ChapterIndexWriteStatus.failed:
        failed++;
    }

    await yieldFrameIfNeeded();
    if (progressWatch.elapsedMilliseconds >= 50 || i + 1 == total) {
      onProgress?.call(i + 1, total);
      progressWatch.reset();
    }
  }

  return ChapterIndexRebuildResult(
    written: written,
    skippedExisting: skippedExisting,
    skippedNoChapters: skippedNoChapters,
    skippedMissingDir: skippedMissingDir,
    skippedRemoved: skippedRemoved,
    failed: failed,
  );
}

/// Reads `{dirName: displayTitle}` from [localChapterMapFileName] in [comicDir].
/// Returns an empty map when missing, oversized, or malformed.
Future<Map<String, String>> readLocalChapterNames(Directory comicDir) async {
  try {
    final file = File(FilePath.join(comicDir.path, localChapterMapFileName));
    if (!await file.exists()) return const {};
    final size = await file.length();
    if (size <= 0 || size > _maxChapterMapBytes) return const {};
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) return const {};
    final result = <String, String>{};
    for (final entry in decoded.entries) {
      final rawKey = entry.key;
      final rawValue = entry.value;
      if (rawKey is! String || rawValue is! String) continue;
      final key = rawKey.trim();
      final value = rawValue.trim();
      if (key.isEmpty || value.isEmpty) continue;
      result[key] = value;
    }
    return result;
  } catch (error, stack) {
    Log.error('LocalChapterNames', error, stack);
    return const {};
  }
}

/// Sorts [items] using key order in [chapterNames] first, then natural order.
void sortChapterNamesBy<T>(
  List<T> items,
  String Function(T item) nameOf,
  Map<String, String> chapterNames,
) {
  if (chapterNames.isEmpty || items.length < 2) return;
  final order = <String, int>{};
  var index = 0;
  for (final key in chapterNames.keys) {
    order[key] = index++;
  }
  items.sort((a, b) {
    final aName = nameOf(a);
    final bName = nameOf(b);
    final aIndex = order[aName];
    final bIndex = order[bName];
    if (aIndex != null && bIndex != null) {
      return aIndex.compareTo(bIndex);
    }
    if (aIndex != null) return -1;
    if (bIndex != null) return 1;
    return compareComicFileNames(aName, bName);
  });
}
