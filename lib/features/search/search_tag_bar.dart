import 'package:flutter/material.dart';
import 'package:venera_unified/foundation/translations.dart';

/// A compact row of selected search tags shown as dismissible chips.
class SearchTagBar extends StatelessWidget {
  const SearchTagBar({
    super.key,
    required this.labels,
    required this.onRemove,
    this.onAdd,
  });

  /// Labels of the selected tags, in display order.
  final List<String> labels;

  /// Called with the index of the chip to remove.
  final void Function(int index) onRemove;

  /// Optional callback for the "add tag" entry.
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty && onAdd == null) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (var i = 0; i < labels.length; i++)
          InputChip(label: Text(labels[i]), onDeleted: () => onRemove(i)),
        if (onAdd != null)
          ActionChip(
            avatar: const Icon(Icons.add, size: 18),
            label: Text("Add".tl),
            onPressed: onAdd,
          ),
      ],
    );
  }
}
