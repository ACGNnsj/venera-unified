part of 'source_diagnosis_checker.dart';

/// Downloads one comic image through the reader path (A2-03).
///
/// The production implementation resolves the source onImageLoad hook and
/// performs a real download via [ImageDownloader.loadComicImage]. The cache
/// entry is evicted before and after the download so diagnosis always
/// exercises the live path and leaves no residue (A7-06). Tests inject a
/// fake; no real network is touched then.
typedef SourceDiagnosisImageBytesLoader =
    Future<Uint8List> Function({
      required String imageKey,
      required String sourceKey,
      required String comicId,
      required String episodeId,
    });

/// Validates downloaded image bytes by decoding the first frame.
///
/// The production implementation uses the reader-equivalent decode path and
/// releases the codec afterwards (A7-06). Tests inject a fake.
typedef SourceDiagnosisImageBytesValidator =
    Future<void> Function(Uint8List bytes);

/// Production image download: reader path, cache bypassed (A2-03, A7-06).
Future<Uint8List> loadDiagnosisImageBytes({
  required String imageKey,
  required String sourceKey,
  required String comicId,
  required String episodeId,
}) async {
  final cacheKey = '$imageKey@$sourceKey@$comicId@$episodeId';
  await CacheManager().delete(cacheKey);
  try {
    Uint8List? bytes;
    await for (final event in ImageDownloader.loadComicImage(
      imageKey,
      sourceKey,
      comicId,
      episodeId,
    )) {
      if (event.imageBytes != null) bytes = event.imageBytes;
    }
    if (bytes == null) throw StateError('Empty image response');
    return bytes;
  } finally {
    await CacheManager().delete(cacheKey);
  }
}

/// Production image validation: non-empty check plus first-frame decode.
Future<void> validateDiagnosisImageBytes(Uint8List bytes) async {
  if (bytes.isEmpty) throw StateError('Empty image response');
  // Image.decodeImage instantiates a codec, reads the first frame, and
  // releases both the frame and the codec (reader-equivalent path).
  await Image.decodeImage(bytes);
}

/// Internal control-flow marker for structural empty results.
///
/// Unlike bridge/transport failures, these never reach the classifier: the
/// throw site already knows the coarse kind.
class _EmptyResult implements Exception {
  const _EmptyResult(this.kind);
  final DiagnosisFailureKind kind;
}

/// One sample's captured outcome. [_SampleAttempt] never throws.
class _SampleAttempt {
  const _SampleAttempt._({
    required this.rows,
    required this.errors,
    required this.title,
    this.failedStage,
    this.timedOut = false,
  });

  factory _SampleAttempt.passed({
    required List<SourceDiagnosisStageResult> rows,
    required Map<SourceDiagnosisStage, Object> errors,
    required String? title,
  }) => _SampleAttempt._(rows: rows, errors: errors, title: title);

  factory _SampleAttempt.failed({
    required SourceDiagnosisStage stage,
    required List<SourceDiagnosisStageResult> rows,
    required Map<SourceDiagnosisStage, Object> errors,
    required String? title,
  }) => _SampleAttempt._(
    rows: rows,
    errors: errors,
    title: title,
    failedStage: stage,
  );

  factory _SampleAttempt.timeout({
    required List<SourceDiagnosisStageResult> rows,
    required Map<SourceDiagnosisStage, Object> errors,
    required String? title,
  }) => _SampleAttempt._(
    rows: rows,
    errors: errors,
    title: title,
    timedOut: true,
  );

  /// Settled rows for this attempt, in execution order.
  final List<SourceDiagnosisStageResult> rows;

  /// Raw errors keyed by stage. Internal only: used for the redacted log
  /// line, never copied into a report (A5-01).
  final Map<SourceDiagnosisStage, Object> errors;

  /// Best-known sample title: details title when loaded, else catalog title.
  final String? title;
  final SourceDiagnosisStage? failedStage;
  final bool timedOut;
}

/// Furthest failed attempt kept across samples (A3-05).
class _FurthestFailure {
  _FurthestFailure({
    required this.stage,
    required this.rows,
    required this.title,
  });

  final SourceDiagnosisStage stage;
  final List<SourceDiagnosisStageResult> rows;
  final String? title;
}

SourceDiagnosisStatus _statusForKind(DiagnosisFailureKind kind) {
  switch (kind) {
    case DiagnosisFailureKind.timeout:
    case DiagnosisFailureKind.env:
      return SourceDiagnosisStatus.unknown;
    default:
      return SourceDiagnosisStatus.fail;
  }
}

/// Unwrap a failure chain for classification (at most 5 links).
///
/// Bridge failures nest: [FailureDetails.cause] may hold a [DioException]
/// whose own payload holds the transport error, and vice versa.
List<Object> _errorChain(Object error) {
  final chain = <Object>[];
  Object? current = error;
  for (var i = 0; i < 5 && current != null; i++) {
    chain.add(current);
    current = switch (current) {
      FailureDetails details => details.cause,
      DioException dio => dio.error,
      _ => null,
    };
  }
  return chain;
}

bool _isCancellation(Object error) {
  return _errorChain(error).any(
    (link) =>
        link is RequestCancelled ||
        (link is FailureDetails && link.kind == FailureKind.cancelled) ||
        (link is DioException && link.type == DioExceptionType.cancel),
  );
}

/// Auth signals (U-06 implementation threshold).
///
/// A 401/403 status on any [DioException] in the chain wins structurally.
/// String-only failures (legacy Res.error text, script messages) fall back
/// to case-insensitive keyword matching. This is a heuristic: servers that
/// report auth failures any other way classify as network/script instead,
/// which T4/T5 real-source sampling may refine.
bool _isAuthFailure(Object error) {
  final chain = _errorChain(error);
  for (final link in chain) {
    if (link is DioException &&
        (link.response?.statusCode == 401 ||
            link.response?.statusCode == 403)) {
      return true;
    }
  }
  const markers = [
    '401',
    '403',
    'unauthorized',
    'unauthenticated',
    'no permission',
    'login expired',
    'login required',
    'need login',
    'not logged',
    'please login',
    '需要登录',
    '登录过期',
    '登录已过期',
    '登录失效',
    '未登录',
    '请登录',
  ];
  final text = chain.map((link) => link.toString()).join('\n').toLowerCase();
  return markers.any(text.contains);
}

/// Transport signals: typed I/O failures first, message fallback second.
bool _isNetworkFailure(Object error) {
  final chain = _errorChain(error);
  for (final link in chain) {
    if (link is DioException) return true;
    if (link is SocketException ||
        link is HandshakeException ||
        link is CertificateException ||
        link is TlsException ||
        link is HttpException) {
      return true;
    }
  }
  const markers = [
    'dioexception',
    'failed host lookup',
    'no address associated',
    'network is unreachable',
    'connection refused',
    'connection reset',
    'connection closed',
    'connection timed out',
    'socketexception',
    'handshake',
    'certificate',
    'connection abort',
  ];
  final text = chain.map((link) => link.toString()).join('\n').toLowerCase();
  if (markers.any(text.contains)) return true;
  // Bare 5xx mentions in string-only errors (typed responses arrive as
  // DioException and are caught above).
  return RegExp(r'\b5\d\d\b').hasMatch(text);
}

/// Map a caught stage error to its coarse kind (A6).
///
/// [TimeoutException] (our own stage budget, never the bridge) maps to
/// [DiagnosisFailureKind.timeout]; cancelled underlying work maps to
/// [DiagnosisFailureKind.env]. Image-stage failures always map to
/// [DiagnosisFailureKind.image]. Elsewhere auth beats network, and anything
/// unrecognized (JS throws, malformed structures) maps to
/// [DiagnosisFailureKind.script]. Structural kinds (unsupported/empty) are
/// decided by the checker, never by this function.
DiagnosisFailureKind classifyDiagnosisFailure(
  Object error, {
  required SourceDiagnosisStage stage,
}) {
  if (error is TimeoutException) return DiagnosisFailureKind.timeout;
  if (_isCancellation(error)) return DiagnosisFailureKind.env;
  if (stage == SourceDiagnosisStage.image) return DiagnosisFailureKind.image;
  if (_isAuthFailure(error)) return DiagnosisFailureKind.auth;
  if (_isNetworkFailure(error)) return DiagnosisFailureKind.network;
  return DiagnosisFailureKind.script;
}
