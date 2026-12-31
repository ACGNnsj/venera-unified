import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:venera_unified/foundation/appdata.dart';
import 'package:venera_unified/foundation/image_translation/ort_ffi.dart';

/// Local ONNX Runtime execution provider preference for OCR inference.
enum TranslationBackend {
  auto,
  cpu,
  directML,
  coreML,
  xnnpack;

  /// Native ONNX Runtime execution provider name for explicit selection, or
  /// null for [auto] / [cpu].
  String? get ortProviderName => switch (this) {
    TranslationBackend.directML => 'DML',
    TranslationBackend.coreML => 'CoreML',
    TranslationBackend.xnnpack => 'XNNPACK',
    TranslationBackend.auto || TranslationBackend.cpu => null,
  };

  /// Parses a persisted setting string, falling back to [TranslationBackend.auto].
  static TranslationBackend fromSetting(Object? value) {
    if (value is String) {
      for (final backend in TranslationBackend.values) {
        if (backend.name == value) return backend;
      }
    }
    return TranslationBackend.auto;
  }

  /// Maps an ONNX Runtime execution provider name (`'DML'`, `'CoreML'`,
  /// `'XNNPACK'`, `'CPU'`, or null) to its [TranslationBackend].
  static TranslationBackend? fromOrtProvider(String? provider) {
    if (provider == null || provider.isEmpty || provider == 'CPU') {
      return TranslationBackend.cpu;
    }
    return switch (provider) {
      'DML' => TranslationBackend.directML,
      'CoreML' => TranslationBackend.coreML,
      'XNNPACK' => TranslationBackend.xnnpack,
      _ => null,
    };
  }
}

/// Summary of the execution providers used during the most recent OCR run.
class TranslationAccelerationReport {
  const TranslationAccelerationReport({
    required this.used,
    required this.fellBack,
  });

  final Set<TranslationBackend> used;
  final bool fellBack;
}

/// Device-local preference and diagnostics for local ONNX Runtime OCR execution.
abstract final class TranslationAcceleration {
  static const settingKey = 'imageTranslationAcceleration';

  static final lastRun = ValueNotifier<TranslationAccelerationReport?>(null);
  static bool _needsPersist = false;

  static TranslationBackend get selected =>
      TranslationBackend.fromSetting(appdata.settings[settingKey]);

  /// Persists [value] locally on this device and clears stale diagnostics.
  /// Workers automatically recreate sessions on the next run when the selected
  /// mode changes, or callers may also release idle worker sessions eagerly.
  static Future<void> select(
    TranslationBackend value, {
    VoidCallback? onApplied,
  }) async {
    if (selected == value && !_needsPersist) return;
    _needsPersist = true;
    await appdata.updateSettings(
      (draft) => draft[settingKey] = value.name,
      sync: false,
      persistIfUnchanged: true,
    );
    _needsPersist = false;
    lastRun.value = null;
    onApplied?.call();
  }

  /// Records the providers actually used by the latest OCR page run.
  static void recordRun({
    required Iterable<String> usedProviders,
    required bool fellBack,
  }) {
    final used = <TranslationBackend>{};
    for (final provider in usedProviders) {
      final mapped = TranslationBackend.fromOrtProvider(provider);
      if (mapped != null) {
        used.add(mapped);
      }
    }
    if (used.isEmpty) return;
    lastRun.value = TranslationAccelerationReport(
      used: Set.unmodifiable(used),
      fellBack: fellBack,
    );
  }

  /// Probes which hardware execution providers can be attached on this device.
  /// Runs in a background isolate so native library loading never blocks UI.
  static Future<List<TranslationBackend>> available() {
    return Isolate.run(() {
      try {
        final probes = OrtRuntime.open().probeExecutionProviders();
        final backends = <TranslationBackend>[];
        for (final probe in probes) {
          if (!probe.available) continue;
          final backend = TranslationBackend.fromOrtProvider(probe.name);
          if (backend != null &&
              backend != TranslationBackend.cpu &&
              !backends.contains(backend)) {
            backends.add(backend);
          }
        }
        return backends;
      } catch (_) {
        return const <TranslationBackend>[];
      }
    });
  }
}
