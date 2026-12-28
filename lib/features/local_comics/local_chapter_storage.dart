import 'dart:convert';

import 'package:venera_saf/venera_saf.dart';
import 'package:venera_unified/features/comic_storage/comic_storage.dart';
import 'package:venera_unified/foundation/file_system.dart' show FilePath;
import 'package:venera_unified/foundation/log.dart';

import 'local_comic_model.dart';

/// Persisted mapping from chapter directory names to display titles.
const localChapterMapFileName = 'venera_chapters.json';

const _maxChapterMapBytes = 2 * 1024 * 1024;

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

/// Persists [localChapterMapFileName] inside [baseDir] for [comic].
/// Deletes the file if no downloaded chapters remain.
Future<void> writeLocalChapterNames(
  LocalComic comic, {
  required String baseDir,
}) async {
  try {
    final dir = Directory(baseDir);
    if (!await dir.exists()) return;
    final mapping = buildLocalChapterNameMap(comic);
    if (mapping.isEmpty) {
      await deleteLocalChapterNames(baseDir);
      return;
    }
    final content = const JsonEncoder.withIndent('  ').convert(mapping);
    final targetPath = FilePath.join(baseDir, localChapterMapFileName);
    if (dir is AndroidDirectory) {
      await File(targetPath).writeAsString(content);
      return;
    }
    final tempPath = '$targetPath.tmp';
    final tempFile = File(tempPath);
    await tempFile.writeAsString(content);
    try {
      await tempFile.rename(targetPath);
    } catch (_) {
      await File(targetPath).writeAsString(content);
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  } catch (error, stack) {
    Log.error('LocalChapterNames', error, stack);
  }
}

/// Removes [localChapterMapFileName] from [baseDir] if present.
Future<void> deleteLocalChapterNames(String baseDir) async {
  try {
    final file = File(FilePath.join(baseDir, localChapterMapFileName));
    if (await file.exists()) {
      await file.delete();
    }
  } catch (error, stack) {
    Log.error('LocalChapterNames', error, stack);
  }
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
