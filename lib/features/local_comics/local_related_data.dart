import 'package:sqlite3/sqlite3.dart';
import 'package:venera_unified/features/history/history_api.dart';

import 'local_comic_model.dart';

/// The two cross-library operations a local library owns. SQL coordination and
/// related cache publication stay in the managed adapter (app_runtime), which
/// the composition root registers through [configureLocalComicRelatedData].
abstract interface class LocalComicRelatedData {
  Future<void> saveMigratedHistory(History history);

  Future<void> deleteRecords({
    required Database localDatabase,
    required List<LocalComic> comics,
    required void Function() markCommitted,
    required void Function() validate,
  });
}

LocalComicRelatedData? _configuredRelatedData;

void configureLocalComicRelatedData(LocalComicRelatedData? relatedData) {
  _configuredRelatedData = relatedData;
}

/// The composition-registered implementation. Throws when accessed before
/// registration so a missing wiring fails loudly instead of silently
/// skipping history/favorites coordination.
LocalComicRelatedData get configuredLocalComicRelatedData =>
    _configuredRelatedData ??
    (throw StateError('Local comic related data is not configured'));
