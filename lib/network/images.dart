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
import 'package:venera_unified/foundation/image_processing.dart';

import 'app_dio.dart';
import 'image_http_client.dart';
import 'image_loading_config.dart';
import 'request_scope.dart';
import 'shared_image_requests.dart';

part 'images_downloader.dart';

typedef ThumbnailLoadingConfigResolver =
    FutureOr<Map<String, dynamic>> Function(String sourceKey, String url);

typedef ThumbnailCoverResolver =
    FutureOr<String?> Function(String sourceKey, String cid);

typedef ComicImageLoadingConfigResolver =
    FutureOr<Map<String, dynamic>> Function(
      String sourceKey,
      String imageKey,
      String cid,
      String eid,
    );

typedef ComicImageLoader =
    Stream<ImageDownloadProgress> Function(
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
