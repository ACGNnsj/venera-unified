import 'package:venera_unified/foundation/operation_failure.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:venera_unified/foundation/cache_manager.dart';
import 'package:venera_unified/foundation/consts.dart';
import 'package:venera_unified/foundation/cover_cache_record.dart';
import 'package:venera_unified/foundation/file_type.dart';
import 'package:venera_unified/foundation/image_processing.dart';

import 'app_dio.dart';
import 'image_http_client.dart';
import 'image_loading_config.dart';
import 'image_request_trace.dart';
import 'request_scope.dart';
import 'shared_image_requests.dart';

part 'images_downloader.dart';

typedef ThumbnailLoadingConfigResolver =
    FutureOr<Map<String, dynamic>> Function(String sourceKey, String url);

typedef ThumbnailCoverResolver = FutureOr<String?> Function(
  String sourceKey,
  String cid,
);

typedef ComicImageLoadingConfigResolver =
    FutureOr<Map<String, dynamic>> Function(
      String sourceKey,
      String imageKey,
      String cid,
      String eid,
    );

typedef ComicImageLoader = Stream<ImageDownloadProgress> Function(
  String imageKey,
  String? sourceKey,
  String cid,
  String eid,
);

class _ThumbnailRecoveryBudget {
  int remaining = 2;

  bool get used => remaining < 2;
}

class ImageDownloadProgress {
  final int currentBytes;

  final int? totalBytes;

  final Uint8List? imageBytes;

  const ImageDownloadProgress({
    required this.currentBytes,
    required this.totalBytes,
    this.imageBytes,
  });
}

Future<Map<String, dynamic>> _resolveImageConfig(
  Future<Map<String, dynamic>> Function() resolve,
  RequestScope? scope,
) async {
  if (scope == null) return resolve();
  Future<Map<String, dynamic>>? resolving;
  try {
    return await scope.run(() => resolving = resolve());
  } catch (_) {
    if (scope.isCancelled && resolving != null) {
      Map<String, dynamic>? discarded;
      try {
        // The cancellation race only ends the caller's wait. Keep ownership
        // of the actual configuration Promise until its result is released.
        discarded = await resolving;
      } catch (error, stack) {
        if (error is ImageLoadingConfigFailure ||
            error is ImageLoadingConfigCleanupFailure) {
          // The parser already released its rejected graph. Its cleanup
          // diagnostics must remain visible to the cancellation waiter.
          rethrow;
        }
        // Custom resolvers can reject with raw reference containers too.
        // Suppress the source failure only after those references are freed.
        ImageLoadingConfigOwner(error).dispose(cause: error, stackTrace: stack);
      }
      discardImageLoadingConfig(discarded);
    }
    rethrow;
  }
}

/// Validates cached reader image bytes, including BMP and WBMP formats whose
/// signatures [detectFileType] does not recognize.
bool isCachedReaderImage(Uint8List data) {
  if (data.length >= 26 && data[0] == 0x42 && data[1] == 0x4d) return true;
  if (_isValidWbmp(data)) return true;
  return data.isNotEmpty && detectFileType(data).mime.startsWith('image/');
}

bool _isValidWbmp(Uint8List data) {
  if (data.length < 5 || data[0] != 0 || data[1] != 0) return false;
  var offset = 2;
  int? readUintVar() {
    var value = 0;
    for (var i = 0; i < 4; i++) {
      if (offset >= data.length) return null;
      final byte = data[offset++];
      value = (value << 7) | (byte & 0x7f);
      if ((byte & 0x80) == 0) return value;
    }
    return null;
  }

  final width = readUintVar();
  final height = readUintVar();
  if (width == null || height == null || width <= 0 || height <= 0) {
    return false;
  }
  final rowBytes = (width + 7) ~/ 8;
  final remaining = data.length - offset;
  return remaining > 0 && rowBytes <= remaining ~/ height;
}
