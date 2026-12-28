import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:venera_unified/features/comic_collection/comic_collection_store.dart';
import 'package:venera_unified/foundation/comic_cover_store.dart';
import 'package:venera_unified/foundation/sqlite_snapshot.dart';

/// Stages stable files for compression. Each DB is internally consistent;
/// this is not a transaction across independent databases and settings.
Future<List<String>> createAppDataSnapshot(
  String dataPath,
  String destinationPath, {
  required String settingsJson,
}) async {
  final entries = <String>[];
  for (final name in ['history.db', 'local_favorite.db', 'cookie.db']) {
    await createSqliteSnapshot(
      p.join(dataPath, name),
      p.join(destinationPath, name),
    );
    entries.add(name);
  }
  File(p.join(destinationPath, 'appdata.json')).writeAsStringSync(settingsJson);
  entries.add('appdata.json');
  final sourceDirectory = Directory(p.join(dataPath, 'comic_source'));
  for (final file in sourceDirectory.listSync()) {
    if (file is! File || p.basename(file.path).endsWith('.tmp')) continue;
    final name = 'comic_source/${p.basename(file.path)}';
    final destination = File(p.join(destinationPath, name));
    destination.parent.createSync(recursive: true);
    file.copySync(destination.path);
    entries.add(name);
  }
  // Only the covers the collections actually reference are backed up: the
  // directory is shared with covers of collections that may never sync.
  final coverDirectory = Directory(
    p.join(dataPath, ComicCollectionStore.coverDirName),
  );
  final parsedSettings = _settingsFromJson(settingsJson);
  final referencedCovers = {
    ...ComicCollectionStore.referencedCoverFileNames(parsedSettings),
    ...ComicCoverStore.referencedFileNames(parsedSettings),
  };
  for (final name in referencedCovers) {
    final file = File(p.join(coverDirectory.path, name));
    if (!file.existsSync()) continue;
    final entry = '${ComicCollectionStore.coverDirName}/$name';
    final destination = File(p.join(destinationPath, entry));
    destination.parent.createSync(recursive: true);
    file.copySync(destination.path);
    entries.add(entry);
  }
  return entries;
}

/// The settings map of an app data document, or null when it is unreadable.
Map<String, dynamic>? _settingsFromJson(String settingsJson) {
  try {
    final decoded = jsonDecode(settingsJson);
    if (decoded is! Map) return null;
    final settings = decoded['settings'];
    if (settings is Map) return Map<String, dynamic>.from(settings);
    if (decoded.containsKey(ComicCollectionStore.settingsKey) ||
        decoded.containsKey(ComicCoverStore.settingsKey)) {
      return Map<String, dynamic>.from(decoded);
    }
    return null;
  } catch (_) {
    return null;
  }
}
