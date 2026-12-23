import 'dart:io';
import 'dart:typed_data';

import 'package:venera_unified/features/local_comics/local.dart';
import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/image_provider/base_image_provider.dart';
import 'package:venera_unified/foundation/local_comic_image.dart';

/// The managed local-library readers: history image providers resolve stored
/// covers and favorite pages through these, while the history feature itself
/// only depends on the typedefs in `foundation/local_comic_image.dart`.
LocalImageReader createManagedLocalImageReader() => (
  readHistoryCover: _readHistoryCover,
  readFavoriteImage: _readFavoriteImage,
);

Future<Uint8List?> _readHistoryCover(
  String id,
  ComicType type,
  void Function() checkStop,
) async {
  var localComic = LocalManager().find(id, type);
  if (localComic != null) {
    final bytes = await localComic.coverFile.readAsBytes();
    checkStop();
    return bytes;
  }
  return null;
}

Future<Uint8List?> _readFavoriteImage({
  required String sourceKey,
  required String cid,
  required String eid,
  required int ep,
  required int page,
  void Function()? checkStop,
}) async {
  checkStop?.call();
  if (page < 1) throw RangeError.range(page, 1, null, 'page');
  final manager = LocalManager();
  final type = ComicType.fromKey(sourceKey);
  final localComic = manager.find(cid, type);
  if (localComic == null) {
    return null;
  }
  Object chapter = ep;
  if (localComic.chapters case final chapters?) {
    // Only imported records without an ID use their one-based ordinal.
    // A missing known ID must never select another chapter after a reorder.
    final chapterId = eid.isNotEmpty
        ? (chapters.ids.contains(eid) ? eid : null)
        : (ep > 0 ? chapters.ids.elementAtOrNull(ep - 1) : null);
    if (chapterId == null ||
        (type != ComicType.local &&
            !localComic.downloadedChapters.contains(chapterId))) {
      return null;
    }
    chapter = chapterId;
  }
  try {
    final images = await manager.getImages(cid, type, chapter);
    checkStop?.call();
    if (page > images.length) return null;
    final path = images[page - 1];
    final data = await File(
      path.startsWith('file://') ? path.substring(7) : path,
    ).readAsBytes();
    checkStop?.call();
    return data;
  } on FileSystemException catch (error) {
    if (checkStop != null &&
        !BaseImageProvider.canRetryAfterFailure(checkStop)) {
      rethrow;
    }
    // Missing downloaded storage may recover online. Permission and other
    // read failures keep their original diagnostics instead of being hidden.
    if (type != ComicType.local &&
        (error is PathNotFoundException ||
            error.osError?.errorCode == 2 ||
            (Platform.isWindows && error.osError?.errorCode == 3))) {
      return null;
    }
    rethrow;
  }
}
