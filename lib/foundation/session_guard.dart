import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'diagnostic_redactor.dart';
import 'native_diagnostics.dart';
import 'run_snapshots.dart';

typedef NativeExitLoader =
    Future<ProcessExitEvidence?> Function({bool withTrace, int? expectedAt});

enum ExitFinding {
  nativeCrash('Native crash'),
  anr('App not responding (ANR)'),
  oom('Low memory / killed by system'),
  unhandledError('Unhandled exception'),
  uncleanExit('Unexpected exit');

  const ExitFinding(this.label);
  final String label;

  static ExitFinding fromName(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return ExitFinding.uncleanExit;
  }
}

/// Redacted local crash / abnormal exit record stored strictly on-device.
class CrashReport {
  const CrashReport({
    required this.id,
    required this.version,
    required this.platform,
    required this.startedAt,
    required this.finding,
    this.endedAt,
    this.exitEvidence,
    this.lastError,
    this.samples = const [],
  });

  final int id;
  final String version;
  final String platform;
  final int startedAt;
  final int? endedAt;
  final ExitFinding finding;
  final ProcessExitEvidence? exitEvidence;
  final String? lastError;
  final List<RunSample> samples;

  int get displayTime => endedAt ?? samples.lastOrNull?.at ?? startedAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'version': version,
    'platform': platform,
    'startedAt': startedAt,
    if (endedAt != null) 'endedAt': endedAt,
    'finding': finding.name,
    if (exitEvidence != null) 'exitEvidence': exitEvidence!.toJson(),
    if (lastError != null) 'lastError': lastError,
    'samples': [for (final sample in samples) sample.toJson()],
  };

  static CrashReport? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final version = raw['version'];
    final platform = raw['platform'];
    final startedAt = raw['startedAt'];
    if (id is! int ||
        version is! String ||
        platform is! String ||
        startedAt is! int) {
      return null;
    }
    return CrashReport(
      id: id,
      version: version,
      platform: platform,
      startedAt: startedAt,
      endedAt: raw['endedAt'] is int ? raw['endedAt'] as int : null,
      finding: ExitFinding.fromName(raw['finding'] as String?),
      exitEvidence: ProcessExitEvidence.fromMap(raw['exitEvidence']),
      lastError: raw['lastError'] is String ? raw['lastError'] as String : null,
      samples: RunSample.decode(raw['samples']),
    );
  }
}

class _SessionMarker {
  const _SessionMarker({
    required this.id,
    required this.version,
    required this.platform,
    required this.startedAt,
    required this.cleanExit,
    this.lastError,
  });

  final int id;
  final String version;
  final String platform;
  final int startedAt;
  final bool cleanExit;
  final String? lastError;

  Map<String, Object?> toJson() => {
    'id': id,
    'version': version,
    'platform': platform,
    'startedAt': startedAt,
    'cleanExit': cleanExit,
    if (lastError != null) 'lastError': lastError,
  };

  static _SessionMarker? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final version = raw['version'];
    final platform = raw['platform'];
    final startedAt = raw['startedAt'];
    final cleanExit = raw['cleanExit'];
    if (id is! int ||
        version is! String ||
        platform is! String ||
        startedAt is! int ||
        cleanExit is! bool) {
      return null;
    }
    return _SessionMarker(
      id: id,
      version: version,
      platform: platform,
      startedAt: startedAt,
      cleanExit: cleanExit,
      lastError: raw['lastError'] is String ? raw['lastError'] as String : null,
    );
  }
}

/// Tracks active app sessions, detects abnormal exits on next startup,
/// correlates Android [ProcessExitEvidence], and keeps the latest 5 redacted
/// reports locally (never uploaded or synced).
class SessionGuard {
  static const maxReports = 5;
  static const _dirName = 'diagnostics';
  static const _sessionFileName = 'current.session';
  static const _historyFileName = 'crash_history.json';

  static Directory? _dir;
  static _SessionMarker? _current;
  static RunSnapshots? _snapshots;
  static Future<void>? _archiving;
  static List<CrashReport> _reports = [];
  static NativeExitLoader _nativeExitLoader = NativeDiagnostics.lastProcessExit;
  static DateTime Function() _clock = DateTime.now;

  static RunSnapshots? get snapshots => _snapshots;

  static List<CrashReport> reports() => List.unmodifiable(_reports);

  static File _sessionFile(Directory dir) =>
      File('${dir.path}/$_sessionFileName');

  static File _historyFile(Directory dir) =>
      File('${dir.path}/$_historyFileName');

  static Future<void> start({
    required String dataPath,
    required String version,
    String? platform,
    NativeExitLoader? nativeExitLoader,
    DateTime Function()? clock,
  }) async {
    _nativeExitLoader = nativeExitLoader ?? NativeDiagnostics.lastProcessExit;
    _clock = clock ?? DateTime.now;
    final dir = Directory('$dataPath/$_dirName');
    _dir = dir;
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
    } catch (_) {
      return;
    }

    _reports = _readHistorySync(dir);
    final previous = _readMarkerSync(dir);
    final nowMs = _clock().millisecondsSinceEpoch;
    final nextId = _nextSessionId(nowMs, previous?.id);

    _archiving = _archiveIfAbnormal(dir, previous, nextId);
    await _archiving;

    final marker = _SessionMarker(
      id: nextId,
      version: version,
      platform: platform ?? Platform.operatingSystem,
      startedAt: nowMs,
      cleanExit: false,
    );
    _current = marker;
    _writeMarkerSync(dir, marker);

    _snapshots?.dispose();
    _snapshots = RunSnapshots(dir, nextId, now: _clock)..setForeground(true);
  }

  static Future<void> archivePreviousRun() =>
      _archiving ?? Future<void>.value();

  static void setForeground(bool value) {
    _snapshots?.setForeground(value);
  }

  static void recordUnhandledError(Object error, StackTrace stack) {
    final dir = _dir;
    final current = _current;
    if (dir == null || current == null) return;
    final redactor = DiagnosticRedactor();
    final rawSummary = '$error\n${stack.toString()}';
    final truncated = rawSummary.length > 2048
        ? '${rawSummary.substring(0, 2048)}\n…(truncated)'
        : rawSummary;
    final updated = _SessionMarker(
      id: current.id,
      version: current.version,
      platform: current.platform,
      startedAt: current.startedAt,
      cleanExit: false,
      lastError: redactor.redact(truncated),
    );
    _current = updated;
    _writeMarkerSync(dir, updated);
  }

  static void markCleanExit() {
    final dir = _dir;
    final current = _current;
    if (dir == null || current == null) return;
    final updated = _SessionMarker(
      id: current.id,
      version: current.version,
      platform: current.platform,
      startedAt: current.startedAt,
      cleanExit: true,
      lastError: current.lastError,
    );
    _current = updated;
    _writeMarkerSync(dir, updated);
    _snapshots?.setForeground(false);
  }

  static Future<void> deleteReport(int id) async {
    final dir = _dir;
    _reports = _reports.where((r) => r.id != id).toList();
    if (dir != null) {
      await _writeHistory(dir, _reports);
    }
  }

  static Future<void> clearReports() async {
    final dir = _dir;
    _reports = [];
    if (dir != null) {
      await _writeHistory(dir, _reports);
    }
  }

  /// Formats a single [report] into a redacted plain-text summary suitable for
  /// clipboard copy or attaching to an issue report.
  static String formatReport(CrashReport report) {
    final redactor = DiagnosticRedactor();
    final buf = StringBuffer();
    buf.writeln('=== Venera Crash & Exit Report ===');
    buf.writeln('Finding: ${report.finding.label}');
    buf.writeln('Version: v${report.version}');
    buf.writeln('Platform: ${report.platform}');
    buf.writeln(
      'Started: ${DateTime.fromMillisecondsSinceEpoch(report.startedAt).toUtc().toIso8601String()}',
    );
    if (report.endedAt != null) {
      buf.writeln(
        'Ended: ${DateTime.fromMillisecondsSinceEpoch(report.endedAt!).toUtc().toIso8601String()}',
      );
    }
    final exit = report.exitEvidence;
    if (exit != null) {
      _appendExitEvidence(buf, exit, redactor);
    }
    if (report.lastError != null && report.lastError!.isNotEmpty) {
      buf.writeln('');
      buf.writeln('--- Unhandled Error ---');
      buf.writeln(redactor.redact(report.lastError!));
    }
    if (report.samples.isNotEmpty) {
      _appendSamples(buf, report.samples);
    }
    return buf.toString().trimRight();
  }

  static void _appendExitEvidence(
    StringBuffer buf,
    ProcessExitEvidence exit,
    DiagnosticRedactor redactor,
  ) {
    buf.writeln('');
    buf.writeln('--- Platform Exit Evidence ---');
    buf.writeln(
      'Reason: ${exit.name} (code=${exit.reason}, status=${exit.status})',
    );
    if (exit.pssKb != null || exit.rssKb != null) {
      buf.writeln(
        'Memory: PSS=${exit.pssKb ?? 0} KiB, RSS=${exit.rssKb ?? 0} KiB',
      );
    }
    if (exit.description.isNotEmpty) {
      buf.writeln('Description: ${redactor.redact(exit.description)}');
    }
    if (exit.tracePreview != null && exit.tracePreview!.isNotEmpty) {
      buf.writeln('Trace:');
      buf.writeln(redactor.redact(exit.tracePreview!));
    }
  }

  static String _isoUtc(int ms) =>
      DateTime.fromMillisecondsSinceEpoch(ms).toUtc().toIso8601String();

  static void _appendSamples(StringBuffer buf, List<RunSample> samples) {
    buf.writeln('');
    buf.writeln('--- Recent Foreground Samples (${samples.length}) ---');
    final tail = samples.length > 10
        ? samples.sublist(samples.length - 10)
        : samples;
    for (final sample in tail) {
      final ts = DateTime.fromMillisecondsSinceEpoch(
        sample.at,
      ).toUtc().toIso8601String();
      buf.writeln('$ts ${jsonEncode(sample.values)}');
    }
  }

  static int _nextSessionId(int nowMs, int? previousId) {
    final maxExisting = _reports.fold<int>(
      previousId ?? 0,
      (acc, r) => r.id > acc ? r.id : acc,
    );
    return nowMs > maxExisting ? nowMs : maxExisting + 1;
  }

  static Future<void> _archiveIfAbnormal(
    Directory dir,
    _SessionMarker? previous,
    int currentId,
  ) async {
    if (previous == null) return;
    final samples = RunSnapshots.take(dir, previous.id);
    if (previous.cleanExit && previous.lastError == null) return;

    ProcessExitEvidence? exitEvidence;
    try {
      final candidate = await _nativeExitLoader(withTrace: true);
      if (candidate != null && _belongsToSession(candidate, previous)) {
        final redactor = DiagnosticRedactor();
        exitEvidence = ProcessExitEvidence(
          kind: candidate.kind,
          name: candidate.name,
          reason: candidate.reason,
          description: redactor.redact(candidate.description),
          at: candidate.at,
          status: candidate.status,
          pssKb: candidate.pssKb,
          rssKb: candidate.rssKb,
          format: candidate.format,
          tracePreview: candidate.tracePreview == null
              ? null
              : redactor.redact(candidate.tracePreview!),
        );
      }
    } catch (_) {
      // Native evidence is best-effort.
    }

    // If Android explicitly confirms the user/system ended the app normally
    // and there was no unhandled Dart error, do not file a false crash report.
    if (exitEvidence != null &&
        exitEvidence.isCleanEnd &&
        previous.lastError == null) {
      return;
    }

    final finding = _classifyFinding(exitEvidence, previous.lastError);
    final report = CrashReport(
      id: previous.id,
      version: previous.version,
      platform: previous.platform,
      startedAt: previous.startedAt,
      endedAt: exitEvidence?.at,
      finding: finding,
      exitEvidence: exitEvidence,
      lastError: previous.lastError,
      samples: samples,
    );

    final updated = [
      report,
      ..._reports.where((existing) => existing.id != report.id),
    ];
    if (updated.length > maxReports) {
      updated.removeRange(maxReports, updated.length);
    }
    _reports = updated;
    await _writeHistory(dir, _reports);
  }

  /// Ensures native exit evidence is isolated to [previous] and never attached
  /// to an unrelated or already-recorded adjacent crash.
  static bool _belongsToSession(
    ProcessExitEvidence candidate,
    _SessionMarker previous,
  ) {
    if (candidate.at < previous.startedAt) return false;
    for (final existing in _reports) {
      if (existing.exitEvidence?.at == candidate.at) {
        return false;
      }
    }
    return true;
  }

  static ExitFinding _classifyFinding(
    ProcessExitEvidence? exit,
    String? lastError,
  ) {
    if (exit != null) {
      if (exit.name == 'ANR') return ExitFinding.anr;
      if (exit.name == 'LOW_MEMORY' ||
          exit.name == 'EXCESSIVE_RESOURCE_USAGE') {
        return ExitFinding.oom;
      }
      if (exit.isCrash) return ExitFinding.nativeCrash;
    }
    if (lastError != null && lastError.isNotEmpty) {
      return ExitFinding.unhandledError;
    }
    return ExitFinding.uncleanExit;
  }

  static _SessionMarker? _readMarkerSync(Directory dir) {
    try {
      final file = _sessionFile(dir);
      if (!file.existsSync()) return null;
      return _SessionMarker.fromJson(jsonDecode(file.readAsStringSync()));
    } catch (_) {
      return null;
    }
  }

  static void _writeMarkerSync(Directory dir, _SessionMarker marker) {
    try {
      final file = _sessionFile(dir);
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(jsonEncode(marker.toJson()));
      tmp.renameSync(file.path);
    } catch (_) {}
  }

  static List<CrashReport> _readHistorySync(Directory dir) {
    try {
      final file = _historyFile(dir);
      if (!file.existsSync()) return [];
      final decoded = jsonDecode(file.readAsStringSync());
      if (decoded is! List) return [];
      final parsed = <CrashReport>[];
      for (final item in decoded) {
        final report = CrashReport.fromJson(item);
        if (report != null) parsed.add(report);
      }
      return parsed.take(maxReports).toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _writeHistory(
    Directory dir,
    List<CrashReport> reports,
  ) async {
    try {
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = _historyFile(dir);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(
        jsonEncode([for (final r in reports) r.toJson()]),
      );
      await tmp.rename(file.path);
    } catch (_) {}
  }

  static void dispose() {
    _snapshots?.dispose();
    _snapshots = null;
    _dir = null;
    _current = null;
    _archiving = null;
    _reports = [];
    _nativeExitLoader = NativeDiagnostics.lastProcessExit;
    _clock = DateTime.now;
  }
}
