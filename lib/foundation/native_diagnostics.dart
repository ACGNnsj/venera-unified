import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Platform-reported process exit evidence (Android API 30+ ApplicationExitInfo).
class ProcessExitEvidence {
  const ProcessExitEvidence({
    required this.kind,
    required this.name,
    required this.reason,
    required this.description,
    required this.at,
    required this.status,
    this.pssKb,
    this.rssKb,
    this.format = 'text',
    this.tracePreview,
  });

  final String kind;
  final String name;
  final int reason;
  final String description;
  final int at;
  final int status;
  final int? pssKb;
  final int? rssKb;
  final String format;
  final String? tracePreview;

  bool get isCrash => kind == 'crash';
  bool get isCleanEnd => kind == 'ended';

  Map<String, Object?> toJson() => {
    'kind': kind,
    'name': name,
    'reason': reason,
    'description': description,
    'at': at,
    'status': status,
    if (pssKb != null) 'pssKb': pssKb,
    if (rssKb != null) 'rssKb': rssKb,
    'format': format,
    if (tracePreview != null) 'tracePreview': tracePreview,
  };

  static ProcessExitEvidence? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final kind = raw['kind'];
    final name = raw['name'];
    final reason = raw['reason'];
    final at = raw['at'];
    final status = raw['status'];
    if (kind is! String ||
        name is! String ||
        reason is! int ||
        at is! int ||
        status is! int) {
      return null;
    }
    String? tracePreview;
    final rawTrace = raw['trace'];
    if (rawTrace is Uint8List && rawTrace.isNotEmpty) {
      tracePreview = _decodeTracePreview(rawTrace);
    } else if (raw['tracePreview'] is String) {
      tracePreview = raw['tracePreview'] as String;
    }
    return ProcessExitEvidence(
      kind: kind,
      name: name,
      reason: reason,
      description: raw['description'] is String
          ? raw['description'] as String
          : '',
      at: at,
      status: status,
      pssKb: raw['pssKb'] is int ? raw['pssKb'] as int : null,
      rssKb: raw['rssKb'] is int ? raw['rssKb'] as int : null,
      format: raw['format'] is String ? raw['format'] as String : 'text',
      tracePreview: tracePreview,
    );
  }

  static String _decodeTracePreview(Uint8List bytes) {
    const maxChars = 4096;
    final decoded = utf8.decode(bytes, allowMalformed: true);
    if (decoded.length <= maxChars) return decoded;
    return '${decoded.substring(0, maxChars)}\n…(truncated)';
  }
}

/// Platform bridge for querying native exit evidence.
class NativeDiagnostics {
  static const _channel = MethodChannel('venera/method_channel');

  static Future<ProcessExitEvidence?> lastProcessExit({
    bool withTrace = false,
    int? expectedAt,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMethod<Object?>(
        'getLastProcessExit',
        {
          'withTrace': withTrace,
          if (expectedAt != null) 'expectedAt': expectedAt,
        },
      );
      return ProcessExitEvidence.fromMap(result);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } catch (_) {
      return null;
    }
  }
}
