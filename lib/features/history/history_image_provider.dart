import 'package:venera_unified/foundation/comic_type.dart';
import 'package:venera_unified/foundation/operation_failure.dart';
import 'package:venera_unified/features/history/history_api.dart';
import 'dart:async' show Future, Stream, StreamController;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera_unified/features/comic_source/comic_source_api.dart';
import 'package:venera_unified/features/history/local_image_reader.dart';
import 'package:venera_unified/network/images.dart';
import 'package:venera_unified/network/image_stream.dart';
import 'package:venera_unified/features/history/history_manager.dart';
import 'package:venera_unified/foundation/image_provider/base_image_provider.dart';

class HistoryImageProvider extends BaseImageProvider<HistoryImageProvider> {
  /// Image provider for normal image.
  ///
  /// [url] is the url of the image. Local file path is also supported.
  const HistoryImageProvider(this.history);

  final History history;

  @protected
  Stream<ImageDownloadProgress> loadThumbnail(
    String url,
    String? sourceKey,
    String id,
  ) => ImageDownloader.loadThumbnail(url, sourceKey, id);

  @override
  Future<Uint8List> load(
    StreamController<ImageChunkEvent> chunkEvents,
    void Function() checkStop,
  ) async {
    checkStop();
    final id = history.id;
    final type = history.type;
    var url = history.cover;
    // A local cover is relative to the comic directory and may sit inside a
    // chapter folder (`ch1/01.jpg`), so the type decides, not the slash.
    final localReader = configuredLocalImageReader;
    if (localReader != null &&
        (type == ComicType.local || !url.contains('/'))) {
      final bytes = await localReader.readHistoryCover(id, type, checkStop);
      if (bytes != null) {
        return bytes;
      }
      var comicSource =
          type.comicSource ??
          (throw OperationFailure.message("Comic source not found."));
      final updateMetadata = HistoryManager().metadataUpdaterFor(history);
      var comic = await comicSource.loadComicInfo!(id);
      checkStop();
      url = comic.data.cover;
      final updated = await updateMetadata(cover: url);
      if (updated && history.id == id && history.type == type) {
        history.cover = url;
      }
      checkStop();
    }
    checkStop();
    final bytes = await readImageStream(
      loadThumbnail(url, type.sourceKey, id),
      cancelSignal: BaseImageProvider.cancelSignalOf(checkStop),
      checkStop: checkStop,
      onProgress: (progress) => chunkEvents.add(
        ImageChunkEvent(
          cumulativeBytesLoaded: progress.currentBytes,
          expectedTotalBytes: progress.totalBytes,
        ),
      ),
    );
    checkStop();
    if (bytes == null) {
      throw OperationFailure.message("Error: Empty response body.");
    }
    return bytes;
  }

  @override
  Future<HistoryImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  String get key => "history${history.id}${history.type.value}";
}
