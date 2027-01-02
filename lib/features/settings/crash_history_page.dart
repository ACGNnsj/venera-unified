import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/session_guard.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Displays local crash & unexpected exit reports with redacted preview,
/// one-tap copy, per-item deletion, and history clearing.
class CrashHistoryPage extends StatefulWidget {
  const CrashHistoryPage({super.key});

  @override
  State<CrashHistoryPage> createState() => _CrashHistoryPageState();
}

class _CrashHistoryPageState extends State<CrashHistoryPage> {
  List<CrashReport>? _reports;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _reports = SessionGuard.reports();
    unawaited(_load());
  }

  Future<void> _load() async {
    await SessionGuard.archivePreviousRun();
    if (mounted) {
      setState(() => _reports = SessionGuard.reports());
    }
  }

  Future<void> _confirmDelete([CrashReport? report]) async {
    final confirmed = await showDialog<bool>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          report == null ? 'Clear crash history'.tl : 'Delete this report'.tl,
        ),
        content: Text(
          report == null
              ? 'Delete all saved crash reports from this device?'.tl
              : 'Delete this crash report from this device?'.tl,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(report == null ? 'Clear'.tl : 'Delete'.tl),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _delete(report);
    }
  }

  Future<void> _delete(CrashReport? report) async {
    if (_deleting || !mounted) return;
    setState(() => _deleting = true);
    try {
      if (report == null) {
        await SessionGuard.clearReports();
      } else {
        await SessionGuard.deleteReport(report.id);
      }
    } catch (_) {
      if (mounted) {
        context.showMessage(message: 'Could not delete the report'.tl);
      }
    } finally {
      if (mounted) {
        setState(() {
          _reports = SessionGuard.reports();
          _deleting = false;
        });
      }
    }
  }

  Future<void> _openReport(CrashReport report) async {
    final formatted = SessionGuard.formatReport(report);
    await showDialog<void>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (dialogContext) => AlertDialog(
        title: Text(report.finding.label.tl),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: SelectableText(
              formatted,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text('Close'.tl),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: formatted));
              if (dialogContext.mounted) {
                Navigator.of(dialogContext).pop();
              }
              if (mounted) {
                context.showMessage(message: 'Copied'.tl);
              }
            },
            icon: const Icon(Icons.copy, size: 16),
            label: Text('Copy Report'.tl),
          ),
        ],
      ),
    );
  }

  Widget _entry(CrashReport report) {
    final sample = report.samples.lastOrNull?.values;
    final date = DateTime.fromMillisecondsSinceEpoch(report.displayTime)
        .toString()
        .split('.')
        .first;
    final time = report.endedAt == null
        ? 'Last recorded @time'.tlParams({'time': date})
        : 'Exited @time'.tlParams({'time': date});
    final summary = <String>[
      'v${report.version}',
      if (report.exitEvidence != null) report.exitEvidence!.name,
      if (sample?['page'] case final int page)
        'Page @page'.tlParams({'page': page}),
      if (sample?['rssMiB'] case final int rss) 'RSS $rss MiB',
    ];
    return ListTile(
      enabled: !_deleting,
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      title: Text(report.finding.label.tl),
      subtitle: Text('$time\n${summary.join(' · ')}'),
      isThreeLine: true,
      trailing: IconButton(
        tooltip: 'Delete this report'.tl,
        icon: const Icon(Icons.delete_outline),
        onPressed: _deleting ? null : () => unawaited(_confirmDelete(report)),
      ),
      onTap: () => unawaited(_openReport(report)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reports = _reports;
    final recorder = SessionGuard.snapshots;
    final colors = context.colorScheme;
    return Scaffold(
      appBar: Appbar(
        title: Text('Crashes & unexpected exits'.tl),
        actions: [
          if (reports != null && reports.isNotEmpty)
            IconButton(
              tooltip: 'Clear crash history'.tl,
              onPressed: _deleting ? null : () => unawaited(_confirmDelete()),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                if (recorder != null)
                  Material(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: recorder.detailed,
                      builder: (context, detailed, _) => SwitchListTile(
                        title: Text('Detailed diagnostics'.tl),
                        subtitle: Text(
                          'Sample every second instead of every 5 seconds while in use. Turns off after 10 minutes.'
                              .tl,
                        ),
                        value: detailed,
                        onChanged: recorder.setDetailed,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                  child: Text(
                    'The last 5 reports stay on this device. Nothing is uploaded automatically or synced with WebDAV.'
                        .tl,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
                if (reports == null)
                  Center(
                    child: CircularProgressIndicator(
                      value: MediaQuery.disableAnimationsOf(context)
                          ? 0.5
                          : null,
                    ),
                  )
                else if (reports.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Column(
                      children: [
                        Icon(
                          Icons.history_outlined,
                          size: 36,
                          color: colors.outline,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No crashes or unexpected exits recorded'.tl,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  )
                else
                  for (final report in reports) _entry(report),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
