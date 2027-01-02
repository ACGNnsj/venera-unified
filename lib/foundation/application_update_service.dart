import 'dart:async';
import 'dart:convert';

import 'package:venera_unified/network/app_dio.dart'
    show Dio, DioException, DioExceptionType, Options, RHttpAdapter;
import 'package:venera_unified/network/request_scope.dart';

import 'operation_failure.dart';
import 'application_release.dart';
import 'application_update_reminder.dart';
import 'release_version.dart';

/// A release selected for in-app installation: the normalized version plus
/// the raw payload (title/body/url/assets) for the update feature to parse.
///
/// Returned by [ApplicationUpdateService.checkInstallableRelease], which
/// shares [ApplicationUpdateService.check]'s channel semantics
/// ([allowsPrereleaseUpdates]/[selectPublishedReleaseVersion]/
/// [shouldNotifyRelease]) but keeps the release body instead of reducing it
/// to a version string.
typedef InstallableApplicationRelease = ({
  String version,
  String title,
  String body,
  String url,
  List<Map<String, dynamic>> assets,
});

/// Owns actual HTTP completion independently of the page showing its result.
class ApplicationUpdateService {
  /// Public release-metadata endpoint shared by [check] and
  /// [checkInstallableRelease]. A named constant so flavor tests can pin
  /// the URL deterministically without hitting the live network.
  static const releasesApiBase =
      'https://api.github.com/repos/ACGNnsj/venera-unified/releases';

  ApplicationUpdateService({
    required Dio Function() createClient,
    required String Function() currentVersion,
    this.enabled = true,
    this.forHarmonyOS = false,
    this.forAndroidTv = false,
    this.requestTimeout = const Duration(seconds: 30),
    this.reminder,
  }) : _createClient = createClient,
       _currentVersion = currentVersion;

  final Dio Function() _createClient;
  final String Function() _currentVersion;
  final bool enabled;
  final bool forHarmonyOS;
  final bool forAndroidTv;
  final Duration requestTimeout;
  final ApplicationUpdateReminder? reminder;
  ApplicationUpdateReminderLease? _reminderLease;
  final _pending = <RequestScope, Future<void>>{};
  final _cleanupFailures = <ApplicationUpdateCleanupFailure>[];
  bool _closed = false;
  Future<void>? _closing;

  Future<String?> check({RequestScope? scope}) {
    if (_closed) {
      return Future.error(StateError('Application updates are closed'));
    }
    final owned = RequestScope(parent: scope);
    final completion = Completer<String?>();
    final settled = completion.future
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          owned.dispose();
          _pending.remove(owned);
        });
    // Registration precedes injected callbacks, which may reenter close.
    _pending[owned] = settled;
    _check(owned).then(completion.complete, onError: completion.completeError);
    return completion.future;
  }

  /// Same fetch and channel semantics as [check], but returns the selected
  /// release payload (for asset download) instead of just its version.
  /// Returns null when no release is newer than the current version.
  Future<InstallableApplicationRelease?> checkInstallableRelease({
    RequestScope? scope,
  }) {
    if (_closed) {
      return Future.error(StateError('Application updates are closed'));
    }
    final owned = RequestScope(parent: scope);
    final completion = Completer<InstallableApplicationRelease?>();
    final settled = completion.future
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          owned.dispose();
          _pending.remove(owned);
        });
    // Registration precedes injected callbacks, which may reenter close.
    _pending[owned] = settled;
    _checkInstallable(owned)
        .then(completion.complete, onError: completion.completeError);
    return completion.future;
  }

  Future<String?> _check(RequestScope scope) async {
    scope.check();
    if (!enabled) return null;
    final version = _currentVersion();
    scope.check();
    final dio = _createClient();
    final adapter = dio.httpClientAdapter;
    Object? cause;
    StackTrace? causeStack;
    String? available;
    Timer? deadline;
    var timedOut = false;
    var cancelled = false;
    final failures = <({Object error, StackTrace stack})>[];
    final includePrerelease = allowsPrereleaseUpdates(version);
    final requestUrl = includePrerelease
        ? '$releasesApiBase?per_page=20'
        : '$releasesApiBase/latest';
    try {
      scope.check();
      // Cancel the actual request on expiry, then join native cleanup below.
      // A Future.timeout alone would leave the HTTP operation running.
      deadline = Timer(requestTimeout, () {
        if (!scope.isCancelled) {
          timedOut = true;
          scope.cancel();
        }
      });
      final response = await dio.get<Object?>(
        requestUrl,
        cancelToken: scope.cancelToken,
        options: Options(headers: {'Accept': 'application/vnd.github+json'}),
      );
      scope.check();
      if (response.statusCode != 200) {
        throw FormatException(
          'Unexpected release status: ${response.statusCode}',
        );
      }
      final data = response.data is String
          ? jsonDecode(response.data as String)
          : response.data;
      if (data is! Map && data is! List) {
        throw const FormatException('Invalid release response');
      }
      final releases = data is List ? data : [data];
      for (final release in releases) {
        if (release is! Map ||
            release['tag_name'] is! String ||
            (release['tag_name'] as String).trim().isEmpty) {
          throw const FormatException('Invalid release metadata');
        }
      }
      final latest = selectPublishedReleaseVersion(
        forAndroidTv
            ? releases.where(_hasTvPackage).toList()
            : forHarmonyOS
            ? releases.where(_hasHarmonyPackage).toList()
            : data,
        includePrerelease: includePrerelease,
      );
      available = latest != null && shouldNotifyRelease(latest, version)
          ? latest
          : null;
      if (available != null) {
        _reminderLease = reminder?.reserve();
      } else {
        releaseReminder();
      }
    } catch (error, stack) {
      cause = timedOut
          ? TimeoutException(
              'Application update request timed out',
              requestTimeout,
            )
          : error;
      causeStack = stack;
      cancelled = scope.isCancelled && !timedOut;
    } finally {
      deadline?.cancel();
      Future<void> release(FutureOr<void> Function() action) async {
        try {
          await action();
        } catch (error, stack) {
          failures.add((error: error, stack: stack));
        }
      }

      await release(() => dio.close(force: true));
      if (adapter is RHttpAdapter) await release(adapter.waitForIdle);
    }
    if (failures.isNotEmpty) {
      final failure = ApplicationUpdateCleanupFailure(
        failures,
        cause: cause,
        stackTrace: causeStack,
      );
      _cleanupFailures.add(failure);
      throw failure;
    }
    if (cancelled) throw const RequestCancelled();
    if (cause != null) {
      Error.throwWithStackTrace(
        ApplicationUpdateFailure(
          error: cause,
          stack: causeStack!,
          requestUrl: requestUrl,
        ),
        causeStack,
      );
    }
    scope.check();
    return available;
  }

  Future<InstallableApplicationRelease?> _checkInstallable(
    RequestScope scope,
  ) async {
    scope.check();
    final version = _currentVersion();
    scope.check();
    final dio = _createClient();
    final adapter = dio.httpClientAdapter;
    Object? cause;
    StackTrace? causeStack;
    Timer? deadline;
    var timedOut = false;
    var cancelled = false;
    final failures = <({Object error, StackTrace stack})>[];
    InstallableApplicationRelease? installable;
    try {
      scope.check();
      deadline = Timer(requestTimeout, () {
        if (!scope.isCancelled) {
          timedOut = true;
          scope.cancel();
        }
      });
      final includePrerelease = allowsPrereleaseUpdates(version);
      final response = await dio.get<Object?>(
        includePrerelease
            ? '$releasesApiBase?per_page=20'
            : '$releasesApiBase/latest',
        cancelToken: scope.cancelToken,
        options: Options(headers: {'Accept': 'application/vnd.github+json'}),
      );
      scope.check();
      if (response.statusCode != 200) {
        throw FormatException(
          'Unexpected release status: ${response.statusCode}',
        );
      }
      final data = response.data is String
          ? jsonDecode(response.data as String)
          : response.data;
      if (data is! Map && data is! List) {
        throw const FormatException('Invalid release response');
      }
      final releases = data is List ? data : [data];
      for (final release in releases) {
        if (release is! Map ||
            release['tag_name'] is! String ||
            (release['tag_name'] as String).trim().isEmpty) {
          throw const FormatException('Invalid release metadata');
        }
      }
      final latest = selectPublishedReleaseVersion(
        forHarmonyOS ? releases.where(_hasHarmonyPackage).toList() : data,
        includePrerelease: includePrerelease,
      );
      if (latest != null && shouldNotifyRelease(latest, version)) {
        final release = releases.cast<Map>().firstWhere(
          (release) =>
              (release['tag_name'] as String).replaceFirst(
                RegExp(r'^[vV]'),
                '',
              ) ==
              latest,
        );
        final tag = (release['tag_name'] as String).trim();
        final name = release['name']?.toString().trim() ?? '';
        installable = (
          version: latest,
          title: name.isEmpty ? tag : name,
          body: release['body']?.toString().trim() ?? '',
          url:
              release['html_url']?.toString() ??
              'https://github.com/ACGNnsj/venera-unified/releases',
          assets: verifiedReleaseAssets(
            (release['assets'] as List? ?? const []).whereType<Map>(),
            tag,
          ),
        );
      }
      if (installable != null) {
        _reminderLease = reminder?.reserve();
      } else {
        releaseReminder();
      }
    } catch (error, stack) {
      cause = timedOut
          ? TimeoutException(
              'Application update request timed out',
              requestTimeout,
            )
          : error;
      causeStack = stack;
      cancelled = scope.isCancelled && !timedOut;
    } finally {
      deadline?.cancel();
      Future<void> release(FutureOr<void> Function() action) async {
        try {
          await action();
        } catch (error, stack) {
          failures.add((error: error, stack: stack));
        }
      }

      await release(() => dio.close(force: true));
      if (adapter is RHttpAdapter) await release(adapter.waitForIdle);
    }
    if (failures.isNotEmpty) {
      final failure = ApplicationUpdateCleanupFailure(
        failures,
        cause: cause,
        stackTrace: causeStack,
      );
      _cleanupFailures.add(failure);
      throw failure;
    }
    if (cancelled) throw const RequestCancelled();
    if (cause != null) {
      Error.throwWithStackTrace(
        OperationFailure(
          message: 'Failed to check application updates',
          cause: cause,
          stackTrace: causeStack!,
        ),
        causeStack,
      );
    }
    scope.check();
    return installable;
  }

  static bool _hasHarmonyPackage(Object? release) {
    if (release is! Map || release['assets'] is! List) return false;
    final version = (release['tag_name'] as String).replaceFirst(
      RegExp(r'^[vV]'),
      '',
    );
    final uploaded = (release['assets'] as List).whereType<Map>().where(
      (asset) =>
          asset['state'] == 'uploaded' &&
          asset['size'] is num &&
          (asset['size'] as num) > 0,
    );
    return [
      'VeneraNext-$version-harmonyos-arm64-unsigned.hap',
      'harmonyos-manifest.json',
    ].every((name) => uploaded.any((asset) => asset['name'] == name));
  }

  static bool _hasTvPackage(Object? release) {
    if (release is! Map || release['assets'] is! List) return false;
    final version = (release['tag_name'] as String).replaceFirst(
      RegExp(r'^[vV]'),
      '',
    );
    // Updates open the release page, never download a guessed mobile APK.
    // Require the universal TV package so the offered release is installable.
    return (release['assets'] as List).whereType<Map>().any(
      (asset) =>
          asset['name'] == 'VeneraUnified-$version-android-tv.apk' &&
          asset['state'] == 'uploaded' &&
          asset['size'] is num &&
          (asset['size'] as num) > 0,
    );
  }

  Future<void> closeAndWait() {
    final closing = _closing;
    if (closing != null) return closing;
    _closed = true;
    releaseReminder();
    final done = Completer<void>();
    _closing = done.future;
    for (final scope in _pending.keys.toList()) {
      scope.cancel();
    }
    _drain().then(done.complete, onError: done.completeError);
    return done.future;
  }

  Future<void> _drain() async {
    while (_pending.isNotEmpty) {
      await Future.wait(_pending.values.toList());
    }
    if (_cleanupFailures.isNotEmpty) {
      throw ApplicationUpdateCleanupFailure([
        for (final failure in _cleanupFailures)
          (error: failure, stack: failure.stackTrace ?? StackTrace.current),
      ]);
    }
  }

  /// Records the reserved daily reminder only after a dialog was displayed.
  void markReminderShown() => unawaited(_reminderLease?.markShown());

  /// Frees a reservation that was never displayed.
  void releaseReminder() {
    _reminderLease?.release();
    _reminderLease = null;
  }
}

enum ApplicationUpdateFailureReason {
  timeout,
  connection,
  rateLimit,
  http,
  metadata,
  unknown,
}

class ApplicationUpdateFailure extends OperationFailure {
  ApplicationUpdateFailure({
    required Object error,
    required StackTrace stack,
    required String requestUrl,
  }) : reason = _reason(error),
       statusCode = error is DioException ? error.response?.statusCode : null,
       super(
         message:
             'Failed to check application updates\nGET $requestUrl\n$error'
             '${_responseDiagnostics(error)}',
         cause: error,
         stackTrace: stack,
       );

  final ApplicationUpdateFailureReason reason;
  final int? statusCode;

  static ApplicationUpdateFailureReason _reason(Object error) {
    if (error is TimeoutException) {
      return ApplicationUpdateFailureReason.timeout;
    }
    if (error is FormatException) {
      return ApplicationUpdateFailureReason.metadata;
    }
    if (error is! DioException) return ApplicationUpdateFailureReason.unknown;
    final response = error.response;
    final data = response?.data;
    if (response?.statusCode == 429 ||
        (response?.statusCode == 403 &&
            (response?.headers.map['x-ratelimit-remaining']?.contains('0') ==
                    true ||
                (data is Map &&
                    data['message'] is String &&
                    (data['message'] as String).toLowerCase().contains(
                      'rate limit',
                    ))))) {
      return ApplicationUpdateFailureReason.rateLimit;
    }
    if (error.error is FormatException) {
      return ApplicationUpdateFailureReason.metadata;
    }
    return switch (error.type) {
      DioExceptionType.connectionTimeout ||
      DioExceptionType.sendTimeout ||
      DioExceptionType.receiveTimeout => ApplicationUpdateFailureReason.timeout,
      DioExceptionType.connectionError || DioExceptionType.badCertificate =>
        ApplicationUpdateFailureReason.connection,
      DioExceptionType.badResponse => ApplicationUpdateFailureReason.http,
      _ => ApplicationUpdateFailureReason.unknown,
    };
  }

  static String _responseDiagnostics(Object error) {
    if (error is! DioException || error.response == null) return '';
    final response = error.response!;
    final diagnostics = ['HTTP ${response.statusCode}'];
    for (final name in [
      'x-ratelimit-remaining',
      'x-ratelimit-reset',
      'retry-after',
    ]) {
      final values = response.headers.map[name];
      if (values != null) diagnostics.add('$name: ${values.join(', ')}');
    }
    final data = response.data;
    if (data is Map && data['message'] is String) {
      diagnostics.add(data['message'] as String);
    }
    return '\n${diagnostics.join('\n')}';
  }
}

class ApplicationUpdateCleanupFailure implements FailureDetails {
  ApplicationUpdateCleanupFailure(
    Iterable<({Object error, StackTrace stack})> failures, {
    this.cause,
    this.stackTrace,
  }) : failures = List.unmodifiable(failures);

  final List<({Object error, StackTrace stack})> failures;
  @override
  final Object? cause;
  @override
  final StackTrace? stackTrace;
  @override
  FailureKind get kind => FailureKind.failed;
  @override
  String get message =>
      'Application update cleanup failed: '
      '${failures.map((failure) => failure.error).join('; ')}';
  @override
  String toString() => message;
}
