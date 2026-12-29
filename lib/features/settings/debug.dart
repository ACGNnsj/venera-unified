import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/components/scroll.dart';
import 'package:venera_unified/features/comic_source/comic_source.dart';
import 'package:venera_unified/features/settings/debug_evaluator.dart';
import 'package:venera_unified/features/settings/debug_evaluator_runtime.dart';
import 'package:venera_unified/features/settings/crash_history_page.dart';
import 'package:venera_unified/features/settings/logs.dart';
import 'package:venera_unified/features/settings/setting_components.dart';
import 'package:venera_unified/features/settings/settings_search_scope.dart';
import 'package:venera_unified/foundation/app.dart';
import 'package:venera_unified/foundation/application_preferences.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/file_system.dart';
import 'package:venera_unified/foundation/js_engine.dart';
import 'package:venera_unified/foundation/log.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';

void _reportDebugFailure(Object error, StackTrace stack) {
  try {
    Log.error('JS Evaluator', error, stack);
  } catch (_) {
    // Logging is best effort; the operation still retains its original failure.
  }
}

class CacheDiskBreakdown {
  const CacheDiskBreakdown({
    required this.staging,
    required this.imageDiskCache,
    required this.other,
    required this.otherEntries,
  });

  final (int, int) staging;
  final (int, int) imageDiskCache;
  final (int, int) other;
  final Map<String, (int, int)> otherEntries;

  (int, int) get total => (
    staging.$1 + imageDiskCache.$1 + other.$1,
    staging.$2 + imageDiskCache.$2 + other.$2,
  );
}

const _imageDiskCacheDirName = 'cache';
const _safStagingDirName = 'saf_download_staging';
const _archiveDownloadStagingPrefix = 'archive-download-';

bool _isDownloadStagingEntry(String name) =>
    name == _safStagingDirName ||
    name.startsWith(_archiveDownloadStagingPrefix);

Future<int> _fileLengthSafe(File file) async {
  try {
    return await file.length();
  } catch (_) {
    return 0;
  }
}

Future<(int, int)> _measureDirectoryStats(String dirPath) async {
  final dir = Directory(dirPath);
  if (!await dir.exists()) return (0, 0);
  var files = 0;
  var bytes = 0;

  Future<void> walk(Directory current) async {
    try {
      await for (final entity in current.list(followLinks: false)) {
        if (entity is File) {
          files++;
          bytes += await _fileLengthSafe(entity);
        } else if (entity is Directory) {
          await walk(entity);
        }
      }
    } catch (_) {}
  }

  await walk(dir);
  return (files, bytes);
}

Future<CacheDiskBreakdown> measureCacheDiskBreakdown(String cachePath) async {
  final root = Directory(cachePath);
  var stagingFiles = 0;
  var stagingBytes = 0;
  var imageFiles = 0;
  var imageBytes = 0;
  var otherFiles = 0;
  var otherBytes = 0;
  final otherEntries = <String, (int, int)>{};

  if (await root.exists()) {
    await for (final entity in root.list(followLinks: false)) {
      final name = entity.name;
      final (int files, int bytes) stats;
      if (entity is File) {
        stats = (1, await _fileLengthSafe(entity));
      } else if (entity is Directory) {
        stats = await _measureDirectoryStats(entity.path);
      } else {
        continue;
      }

      if (_isDownloadStagingEntry(name)) {
        stagingFiles += stats.$1;
        stagingBytes += stats.$2;
      } else if (name == _imageDiskCacheDirName) {
        imageFiles += stats.$1;
        imageBytes += stats.$2;
      } else {
        otherFiles += stats.$1;
        otherBytes += stats.$2;
        if (stats.$1 > 0 || stats.$2 > 0) {
          otherEntries[name] = stats;
        }
      }
    }
  }

  return CacheDiskBreakdown(
    staging: (stagingFiles, stagingBytes),
    imageDiskCache: (imageFiles, imageBytes),
    other: (otherFiles, otherBytes),
    otherEntries: otherEntries,
  );
}

String describeOtherCacheEntry(String name) {
  if (name == 'oat_primary') {
    return "Android runtime cache (safe to ignore)".tl;
  }
  if (name == 'image_favorites') {
    return "Image favorites cache".tl;
  }
  if (name == 'updates') {
    return "App update packages".tl;
  }
  if (name.startsWith('archive_staging_') ||
      name.startsWith('cbz_import_') ||
      name.startsWith('cbz_collection_')) {
    return "Archive extraction temp".tl;
  }
  if (name == 'cbz_export' ||
      name == 'cbz_export_split' ||
      name.startsWith('comics-export-') ||
      name.startsWith('.app_data_export_')) {
    return "Export temp".tl;
  }
  if (name == 'import_data_temp' ||
      name == 'temp_data' ||
      name.startsWith('restore_')) {
    return "Import / restore temp".tl;
  }
  if (name == 'source_edit') {
    return "Source script editor temp".tl;
  }
  if (name == 'local_cover_cache') {
    return "Local cover cache".tl;
  }
  if (name == 'local_comic_sizes.json') {
    return "Local comic size cache".tl;
  }
  return name;
}

class DebugPage extends StatefulWidget {
  const DebugPage({super.key, this.evaluate, this.cachePath, this.measureDisk});

  final FutureOr<Object?> Function(String code)? evaluate;
  final String? cachePath;
  final Future<CacheDiskBreakdown> Function(String cachePath)? measureDisk;

  @override
  State<DebugPage> createState() => DebugPageState();
}

class DebugPageState extends State<DebugPage> {
  final controller = TextEditingController();

  var result = "";
  bool running = false;
  bool reloading = false;
  CacheDiskBreakdown? _diskBreakdown;
  int _measureGeneration = 0;
  bool _measuringDisk = false;

  @override
  void dispose() {
    _measureGeneration++;
    controller.dispose();
    super.dispose();
  }

  Future<void> run() async {
    if (running) return;
    setState(() {
      running = true;
      result = 'Loading'.tl;
    });
    try {
      final evaluate = widget.evaluate;
      final evaluator = evaluate == null
          ? createDebugEvaluator(JsEngine())
          : DebugEvaluator(
              evaluate: evaluate,
              release: discardJsResult,
              drain: drainJsResultDescendants,
            );
      final operation = evaluator.start(controller.text);
      unawaited(
        operation.completion.then<void>((_) {}, onError: _reportDebugFailure),
      );
      final output = await operation.result;
      if (mounted) setState(() => result = output);
    } catch (error) {
      if (mounted) setState(() => result = error.toString());
    } finally {
      if (mounted) setState(() => running = false);
    }
  }

  Future<void> reload() async {
    if (reloading) return;
    setState(() => reloading = true);
    try {
      await ComicSourceManager().reloadForDebug();
      if (mounted) setState(() => result = 'Source reloaded'.tl);
    } catch (error) {
      if (mounted) setState(() => result = error.toString());
    } finally {
      if (mounted) setState(() => reloading = false);
    }
  }

  Future<void> refreshDiskSizes() async {
    if (_measuringDisk) return;
    final generation = ++_measureGeneration;
    setState(() => _measuringDisk = true);
    try {
      final targetPath = widget.cachePath ?? App.cachePath;
      final measure = widget.measureDisk ?? measureCacheDiskBreakdown;
      final breakdown = await measure(targetPath);
      if (!mounted || generation != _measureGeneration) return;
      setState(() => _diskBreakdown = breakdown);
    } catch (error) {
      if (mounted && generation == _measureGeneration) {
        context.showMessage(message: error.toString());
      }
    } finally {
      if (mounted && generation == _measureGeneration) {
        setState(() => _measuringDisk = false);
      }
    }
  }

  List<MapEntry<String, (int, int)>> _sortedOtherCacheEntries(
    Map<String, (int, int)> entries,
  ) {
    return entries.entries.toList()..sort((a, b) {
      final byBytes = b.value.$2.compareTo(a.value.$2);
      return byBytes != 0 ? byBytes : a.key.compareTo(b.key);
    });
  }

  String _formatDiskStatsValue((int, int)? stats, {String? templateKey}) {
    if (stats == null) {
      return "Tap Measure disk below".tl;
    }
    final key = templateKey ?? "@files files / @size";
    return key.tlParams({
      'files': stats.$1,
      'size': bytesToReadableString(stats.$2),
    });
  }

  String _formatOtherCacheSummary(CacheDiskBreakdown breakdown) {
    final base = _formatDiskStatsValue(breakdown.other);
    if (breakdown.other.$1 == 0 || breakdown.otherEntries.isEmpty) {
      return "$base (${'None'.tl})";
    }
    final lines = _sortedOtherCacheEntries(breakdown.otherEntries).map((entry) {
      final desc = describeOtherCacheEntry(entry.key);
      final label = desc == entry.key ? entry.key : "${entry.key} · $desc";
      return "  - $label: ${_formatDiskStatsValue(entry.value)}";
    });
    return "$base\n${lines.join('\n')}";
  }

  String _buildDiagnosticSnapshot() {
    final imageCache = PaintingBinding.instance.imageCache;
    final buf = StringBuffer()
      ..writeln("Disk & Memory Cache Snapshot")
      ..writeln(
        "- ImageCache: ${imageCache.currentSize} items, "
        "${bytesToReadableString(imageCache.currentSizeBytes)} / "
        "${bytesToReadableString(imageCache.maximumSizeBytes)}",
      );
    final breakdown = _diskBreakdown;
    if (breakdown != null) {
      buf.writeln(
        "- Browsing Disk Cache ($_imageDiskCacheDirName/): "
        "${breakdown.imageDiskCache.$1} files, "
        "${bytesToReadableString(breakdown.imageDiskCache.$2)}",
      );
      buf.writeln(
        "- Download Staging: ${breakdown.staging.$1} files, "
        "${bytesToReadableString(breakdown.staging.$2)}",
      );
      buf.writeln(
        "- Other / System Cache: ${breakdown.other.$1} files, "
        "${bytesToReadableString(breakdown.other.$2)}",
      );
      for (final entry in _sortedOtherCacheEntries(breakdown.otherEntries)) {
        buf.writeln(
          "  - ${entry.key}: ${entry.value.$1} files, "
          "${bytesToReadableString(entry.value.$2)}",
        );
      }
      final total = breakdown.total;
      buf.writeln(
        "- Cache Folder Total: ${total.$1} files, "
        "${bytesToReadableString(total.$2)}",
      );
    }
    return buf.toString().trimRight();
  }

  Future<void> _copySnapshot() async {
    await Clipboard.setData(ClipboardData(text: _buildDiagnosticSnapshot()));
    if (!mounted) return;
    context.showMessage(message: "Snapshot copied".tl);
  }

  Widget _kvRow(String label, String value) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(value, style: const TextStyle(fontSize: 13)),
          ),
        ],
      ),
    );
  }

  Widget _buildDiskCacheCard(BuildContext context) {
    final imageCache = PaintingBinding.instance.imageCache;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: context.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsHighlightedText(
            text: "Disk cache".tl,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          _kvRow(
            "Image cache".tl,
            "@items items · @used / @max".tlParams({
              'items': imageCache.currentSize,
              'used': bytesToReadableString(imageCache.currentSizeBytes),
              'max': bytesToReadableString(imageCache.maximumSizeBytes),
            }),
          ),
          _kvRow(
            "Browsing disk cache".tl,
            _formatDiskStatsValue(
              _diskBreakdown?.imageDiskCache,
              templateKey:
                  "@files files / @size (clear in Settings -> App -> Clear Cache)",
            ),
          ),
          _kvRow(
            "Download staging".tl,
            _formatDiskStatsValue(_diskBreakdown?.staging),
          ),
          _kvRow(
            "Other / system files".tl,
            _diskBreakdown == null
                ? "Tap Measure disk below".tl
                : _formatOtherCacheSummary(_diskBreakdown!),
          ),
          _kvRow(
            "Cache folder total".tl,
            _formatDiskStatsValue(
              _diskBreakdown?.total,
              templateKey: "@files files / @size (sum of above)",
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonal(
                onPressed: _measuringDisk ? null : refreshDiskSizes,
                child: Text(
                  _measuringDisk ? "Measuring...".tl : "Measure disk".tl,
                ),
              ),
              OutlinedButton(
                onPressed: _copySnapshot,
                child: Text("Copy snapshot".tl),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SmoothCustomScrollView(
      cacheExtent: SettingsSearchScope.cacheExtentOf(context),
      slivers: [
        SliverAppbar(title: Text("Debug".tl)),
        CallbackSetting(
          title: "Reload Configs".tl,
          actionTitle: "Reload".tl,
          callback: reload,
        ).toSliver(),
        CallbackSetting(
          title: "Open Log".tl,
          callback: () {
            context.to(() => const LogsPage());
          },
          actionTitle: 'Open'.tl,
        ).toSliver(),
        CallbackSetting(
          title: "Crashes & unexpected exits".tl,
          callback: () {
            context.to(() => const CrashHistoryPage());
          },
          actionTitle: 'Open'.tl,
        ).toSliver(),
        SwitchSetting.preference(
          title: "Ignore Certificate Errors".tl,
          preference: NetworkPreferences.ignoreBadCertificate,
        ).toSliver(),
        SliverToBoxAdapter(
          child: Column(
            children: [
              const SizedBox(height: 8),
              const SettingsHighlightedText(
                text: "JS Evaluator",
                style: TextStyle(fontSize: 16),
              ).toAlign(Alignment.centerLeft).paddingLeft(16),
              Container(
                width: double.infinity,
                height: 200,
                margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                child: TextField(
                  controller: controller,
                  maxLines: null,
                  expands: true,
                  textAlign: TextAlign.start,
                  textAlignVertical: TextAlignVertical.top,
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.all(8),
                  ),
                ),
              ),
              TextButton(
                onPressed: running ? null : run,
                child: Text(running ? 'Loading'.tl : 'Run'.tl),
              ).toAlign(Alignment.centerRight).paddingRight(16),
              const Text(
                "Result",
                style: TextStyle(fontSize: 16),
              ).toAlign(Alignment.centerLeft).paddingLeft(16),
              Container(
                width: double.infinity,
                height: 200,
                margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                decoration: BoxDecoration(
                  border: Border.all(color: context.colorScheme.outline),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(result).paddingAll(4),
                ),
              ),
              _buildDiskCacheCard(context),
            ],
          ),
        ),
      ],
    );
  }
}
