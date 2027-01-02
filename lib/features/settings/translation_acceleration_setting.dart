import 'package:flutter/material.dart';
import 'package:venera_unified/components/message.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_translation/translation_acceleration.dart';
import 'package:venera_unified/foundation/translations.dart';

/// Settings tile and dialog for selecting local OCR hardware acceleration and
/// inspecting which backend the last OCR run actually used.
class TranslationAccelerationSetting extends StatelessWidget {
  const TranslationAccelerationSetting({
    super.key,
    required this.selected,
    required this.onChanged,
    this.available = TranslationAcceleration.available,
  });

  final TranslationBackend selected;
  final Future<void> Function(TranslationBackend) onChanged;
  final Future<List<TranslationBackend>> Function() available;

  static String backendLabel(TranslationBackend backend) => switch (backend) {
    TranslationBackend.auto => 'Automatic'.tl,
    TranslationBackend.cpu => 'CPU only'.tl,
    TranslationBackend.directML => 'DirectML',
    TranslationBackend.coreML => 'Core ML',
    TranslationBackend.xnnpack => 'XNNPACK (CPU)',
  };

  static String formatStatus(TranslationAccelerationReport? report) {
    if (report == null || report.used.isEmpty) return 'No recent OCR run'.tl;
    final modes = report.used.map(
      (backend) =>
          backend == TranslationBackend.cpu ? 'CPU' : backendLabel(backend),
    );
    final last = 'Last OCR run used @modes'.tlParams({
      'modes': modes.join(' + '),
    });
    return report.fellBack ? '$last · ${'CPU fallback used'.tl}' : last;
  }

  Future<void> _choose(BuildContext context) async {
    final choice = await showDialog<TranslationBackend>(
      context: context,
      animationStyle: MediaQuery.disableAnimationsOf(context)
          ? AnimationStyle.noAnimation
          : null,
      builder: (_) => _AccelerationDialog(this),
    );
    if (choice == null || choice == selected || !context.mounted) return;
    try {
      await onChanged(choice);
    } catch (_) {
      if (context.mounted) {
        context.showMessage(message: 'Could not save the OCR preference.'.tl);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      title: Text('Local OCR acceleration'.tl),
      subtitle: ValueListenableBuilder<TranslationAccelerationReport?>(
        valueListenable: TranslationAcceleration.lastRun,
        builder: (context, report, _) => Text(
          '${'This device'.tl} · ${backendLabel(selected)}\n${formatStatus(report)}',
        ),
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _choose(context),
    );
  }
}

class _AccelerationDialog extends StatefulWidget {
  const _AccelerationDialog(this.setting);

  final TranslationAccelerationSetting setting;

  @override
  State<_AccelerationDialog> createState() => _AccelerationDialogState();
}

class _AccelerationDialogState extends State<_AccelerationDialog> {
  late final Future<List<TranslationBackend>> _options = Future.sync(
    widget.setting.available,
  );

  Widget? _description(TranslationBackend mode) => switch (mode) {
    TranslationBackend.auto => Text(
      'Tries hardware acceleration on this device, verifies accuracy against the CPU, and falls back to the CPU if needed. The first run may take longer.'
          .tl,
    ),
    TranslationBackend.directML => Text(
      'Microsoft GPU acceleration for Windows. Works with DirectX 12 graphics from NVIDIA, AMD or Intel.'
          .tl,
    ),
    _ => null,
  };

  @override
  Widget build(BuildContext context) {
    final selected = widget.setting.selected;
    return ContentDialog(
      title: 'Local OCR acceleration'.tl,
      content: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: FutureBuilder<List<TranslationBackend>>(
          future: _options,
          builder: (context, snapshot) {
            final modes = [
              TranslationBackend.auto,
              TranslationBackend.cpu,
              ...?snapshot.data,
            ];
            final ready = snapshot.connectionState == ConnectionState.done;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final mode in modes)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      TranslationAccelerationSetting.backendLabel(mode),
                    ),
                    subtitle: _description(mode),
                    selected: selected == mode,
                    trailing: selected == mode ? const Icon(Icons.check) : null,
                    onTap: () => Navigator.pop(context, mode),
                  ),
                if (!ready)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('Checking'.tl),
                  )
                else if (snapshot.hasError)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text('Could not check acceleration options.'.tl),
                  )
                else if (!modes.contains(selected))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      '@mode is unavailable. OCR will use the CPU.'.tlParams({
                        'mode': TranslationAccelerationSetting.backendLabel(
                          selected,
                        ),
                      }),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Available modes vary by device and model. Some steps may still use the CPU. Online translation and text removal are unchanged.'
                      .tl,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
