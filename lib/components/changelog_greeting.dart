import 'package:flutter/material.dart';

/// A short message from the release, independent of the expandable notes.
class ChangelogGreeting extends StatelessWidget {
  const ChangelogGreeting(this.lines, {super.key});

  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(lines.first, style: theme.textTheme.titleMedium),
        if (lines.length > 1) ...[
          const SizedBox(height: 4),
          Text(
            lines[1],
            style: theme.textTheme.bodyMedium?.copyWith(
              fontStyle: FontStyle.italic,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}
