import 'package:flutter/material.dart';
import 'package:venera_unified/foundation/path_prompt.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/routing/app_navigation.dart';

/// HarmonyOS NEXT has no `file_selector` implementation, so the experimental
/// build asks for an absolute path instead of opening a system picker. This
/// keeps archive import and export usable without an extra plugin.
Future<String?> showOhosPathPrompt({
  required String title,
  required String hint,
  String? initialValue,
}) async {
  return showDialog<String>(
    context: appNavigation.rootContext,
    animationStyle: MediaQuery.disableAnimationsOf(appNavigation.rootContext)
        ? AnimationStyle.noAnimation
        : null,
    builder: (_) => _OhosPathPromptDialog(
      title: title,
      hint: hint,
      initialValue: initialValue,
    ),
  );
}

class _OhosPathPromptDialog extends StatefulWidget {
  const _OhosPathPromptDialog({
    required this.title,
    required this.hint,
    this.initialValue,
  });

  final String title;
  final String hint;
  final String? initialValue;

  @override
  State<_OhosPathPromptDialog> createState() => _OhosPathPromptDialogState();
}

class _OhosPathPromptDialogState extends State<_OhosPathPromptDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _submission(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  void _submit() => Navigator.of(context).pop(_submission(_controller.text));

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title.tl),
      scrollable: true,
      content: TextField(
        controller: _controller,
        autofocus: true,
        decoration: InputDecoration(hintText: widget.hint),
        onSubmitted: (value) => Navigator.of(context).pop(_submission(value)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('Cancel'.tl),
        ),
        FilledButton(onPressed: _submit, child: Text('OK'.tl)),
      ],
    );
  }
}

void registerOhosPathPrompt() {
  registerPathPromptHandler(showOhosPathPrompt);
}
