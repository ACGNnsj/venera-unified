import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Conditional-request validators returned by a thumbnail refresh.
@immutable
class ThumbnailValidators {
  const ThumbnailValidators({
    required this.requestKey,
    this.etag,
    this.lastModified,
  });

  final String requestKey;
  final String? etag;
  final String? lastModified;

  Map<String, dynamic> toJson() => {
    'requestKey': requestKey,
    if (etag != null) 'etag': etag,
    if (lastModified != null) 'lastModified': lastModified,
  };

  factory ThumbnailValidators.fromJson(Map<String, dynamic> json) =>
      ThumbnailValidators(
        requestKey: json['requestKey'] as String? ?? '',
        etag: json['etag'] as String?,
        lastModified: json['lastModified'] as String?,
      );

  ThumbnailValidators copyWith({String? etag, String? lastModified}) =>
      ThumbnailValidators(
        requestKey: requestKey,
        etag: etag,
        lastModified: lastModified,
      );

  @override
  bool operator ==(Object other) =>
      other is ThumbnailValidators &&
      other.requestKey == requestKey &&
      other.etag == etag &&
      other.lastModified == lastModified;

  @override
  int get hashCode => Object.hash(requestKey, etag, lastModified);
}

/// Last validated content version for one cover identity.
@immutable
class CoverCacheRecord {
  const CoverCacheRecord({
    required this.url,
    required this.cacheKey,
    required this.checkedAt,
    required this.validators,
  });

  final String url;
  final String cacheKey;
  final DateTime checkedAt;
  final ThumbnailValidators validators;

  Map<String, dynamic> toJson() => {
    'url': url,
    'cacheKey': cacheKey,
    'checkedAt': checkedAt.millisecondsSinceEpoch,
    'validators': validators.toJson(),
  };

  factory CoverCacheRecord.fromJson(Map<String, dynamic> json) =>
      CoverCacheRecord(
        url: json['url'] as String? ?? '',
        cacheKey: json['cacheKey'] as String? ?? '',
        checkedAt: DateTime.fromMillisecondsSinceEpoch(
          (json['checkedAt'] as num?)?.toInt() ?? 0,
        ),
        validators: json['validators'] is Map
            ? ThumbnailValidators.fromJson(
                Map<String, dynamic>.from(json['validators'] as Map),
              )
            : const ThumbnailValidators(requestKey: ''),
      );

  @override
  String toString() => jsonEncode(toJson());
}

@immutable
class ThumbnailRefreshResult {
  const ThumbnailRefreshResult({
    required this.bytes,
    required this.validators,
    this.notModified = false,
  });

  final Uint8List bytes;
  final ThumbnailValidators validators;
  final bool notModified;
}
