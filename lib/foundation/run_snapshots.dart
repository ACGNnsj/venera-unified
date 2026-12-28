import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

typedef ReaderSnapshot = ({String mode, int page, int? width, int? height});

/// Bounded resource & reader sample. Contains only numeric metrics and a
/// whitelisted reader mode string — never titles, URLs, or paths.
class RunSample {
  RunSample(this.at, this.values);

  final int at;
  final Map<String, Object> values;

  Map<String, Object> toJson() => {'at': at, ...values};

  static const _intKeys = {
    'rssMiB',
    'cacheMiB',
    'limitMiB',
    'cached',
    'live',
    'pending',
    'page',
    'width',
    'height',
    'detailed',
  };

  static final _modePattern = RegExp(r'^[A-Za-z0-9_]{1,40}$');

  static List<RunSample> decode(Object? rows) {
    if (rows is! List) return [];
    final samples = <RunSample>[];
    final skipCount = (rows.length - RunSnapshots.limit).clamp(0, rows.length);
    for (final row in rows.skip(skipCount)) {
      if (row is! Map || row['at'] is! int) continue;
      final values = <String, Object>{
        for (final key in _intKeys)
          if (row[key] is int) key: row[key] as int,
      };
      final mode = row['mode'];
      if (mode is String && _modePattern.hasMatch(mode)) {
        values['mode'] = mode;
      }
      if (values.isNotEmpty) {
        samples.add(RunSample(row['at'] as int, values));
      }
    }
    return samples;
  }
}

/// Captures bounded foreground resource & reader snapshots into an isolated
/// atomic file so abnormal exits leave the last complete sample set intact.
class RunSnapshots {
  RunSnapshots(this.directory, this.id, {DateTime Function()? now})
    : now = now ?? DateTime.now;

  final Directory directory;
  final int id;
  final DateTime Function() now;
  final samples = <RunSample>[];
  final readers = <ReaderSnapshot? Function()>[];

  static const window = Duration(seconds: 60);
  static const limit = 64;
  static const detailedDuration = Duration(minutes: 10);

  final detailed = ValueNotifier<bool>(false);
  Timer? _timer;
  Timer? _expiry;
  bool _foreground = false;
  bool _disposed = false;
  bool _writing = false;
  bool _requested = false;
  bool _saved = false;

  void setForeground(bool value) {
    if (_foreground == value || _disposed) return;
    _foreground = value;
    _schedule();
  }

  void setDetailed(bool value) {
    if (detailed.value == value || _disposed) return;
    _expiry?.cancel();
    if (value) {
      _expiry = Timer(detailedDuration, () => setDetailed(false));
    }
    detailed.value = value;
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_foreground) return;
    unawaited(capture());
    _timer = Timer.periodic(
      Duration(seconds: detailed.value ? 1 : 5),
      (_) => unawaited(capture()),
    );
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _expiry?.cancel();
    detailed.dispose();
    readers.clear();
  }

  Map<String, Object> _measure() {
    final values = <String, Object>{if (detailed.value) 'detailed': 1};
    try {
      values['rssMiB'] = ProcessInfo.currentRss >> 20;
    } catch (_) {
      // Some platforms do not expose process memory.
    }
    try {
      final cache = PaintingBinding.instance.imageCache;
      values.addAll({
        'cacheMiB': cache.currentSizeBytes >> 20,
        'limitMiB': cache.maximumSizeBytes >> 20,
        'cached': cache.currentSize,
        'live': cache.liveImageCount,
        'pending': cache.pendingImageCount,
      });
    } catch (_) {
      // The binding may not be initialized in pure unit tests.
    }
    try {
      for (final read in readers.reversed) {
        final reader = read();
        if (reader == null) continue;
        values.addAll({
          'mode': reader.mode,
          'page': reader.page,
          if (reader.width != null) 'width': reader.width!,
          if (reader.height != null) 'height': reader.height!,
        });
        break;
      }
    } catch (_) {
      // Reader state may be transitioning.
    }
    return values;
  }

  Future<void> capture() async {
    if (_disposed) return;
    if (_writing) {
      _requested = true;
      return;
    }
    _writing = true;
    try {
      final at = now().millisecondsSinceEpoch;
      final values = _measure();
      if (_disposed || values.isEmpty) return;
      final before = samples.length;
      samples.removeWhere(
        (s) => s.at < at - window.inMilliseconds || s.at > at,
      );
      if (_saved &&
          samples.isNotEmpty &&
          samples.length == before &&
          mapEquals(samples.last.values, values)) {
        return;
      }
      _saved = false;
      if (samples.length >= limit) samples.removeAt(0);
      samples.add(RunSample(at, values));
      final data = jsonEncode({'id': id, 'samples': samples});
      final file = _file(directory);
      if (!await directory.exists()) {
        await directory.create(recursive: true);
      }
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(data);
      if (!_disposed) {
        await tmp.rename(file.path);
        _saved = true;
      }
    } catch (_) {
      // Best-effort diagnostics must never crash or recurse into logging.
    } finally {
      _writing = false;
      if (_requested && !_disposed) {
        _requested = false;
        unawaited(capture());
      }
    }
  }

  static File _file(Directory dir) => File('${dir.path}/current.samples');

  /// Consumes samples only if they belong to the exact session [id].
  static List<RunSample> take(Directory dir, int? id) {
    final file = _file(dir);
    try {
      if (id != null && file.existsSync() && file.lengthSync() <= 64 * 1024) {
        final json = jsonDecode(file.readAsStringSync());
        if (json is Map && json['id'] == id) {
          return RunSample.decode(json['samples']);
        }
      }
    } catch (_) {
      // Corrupt or truncated samples are discarded cleanly.
    } finally {
      for (final old in [file, File('${file.path}.tmp')]) {
        try {
          if (old.existsSync()) old.deleteSync();
        } catch (_) {}
      }
    }
    return [];
  }
}
