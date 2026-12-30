import 'package:flutter/material.dart';
import 'package:venera_unified/components/appbar.dart';
import 'package:venera_unified/features/reader/pre_translation_tasks.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/image_translation/translation_config.dart';
import 'package:venera_unified/foundation/image_translation/translation_store.dart';
import 'package:venera_unified/foundation/translations.dart';

class SelectPreTranslateChapterPage extends StatefulWidget {
  const SelectPreTranslateChapterPage({
    super.key,
    required this.cid,
    required this.sourceKey,
    required this.title,
    required this.entries,
    this.groups,
    required this.finishSelect,
  });

  final String cid;
  final String sourceKey;
  final String title;
  final List<(String, String)> entries;
  final List<(String, List<int>)>? groups;
  final PreTranslationTask? Function(List<int> selected) finishSelect;

  @override
  State<SelectPreTranslateChapterPage> createState() =>
      _SelectPreTranslateChapterPageState();
}

class _SelectPreTranslateChapterPageState
    extends State<SelectPreTranslateChapterPage> {
  final Set<int> _selected = {};
  int _groupIndex = 0;

  List<int> get _visibleIndices {
    final groups = widget.groups;
    if (groups == null || groups.isEmpty) {
      return List<int>.generate(widget.entries.length, (i) => i);
    }
    return groups[_groupIndex.clamp(0, groups.length - 1)].$2;
  }

  Set<String> _translatedChapterIds() {
    if (!TranslationStore().isInitialized) return const {};
    final config = TranslationConfig.of(widget.cid, widget.sourceKey);
    return TranslationStore()
        .chaptersFor(
          widget.sourceKey,
          widget.cid,
          sourceLang: config.sourceLang,
          targetLang: config.targetLang,
        )
        .map((c) => c.identity.chapterId)
        .toSet();
  }

  String? _statusLabel(String eid, Set<String> translatedIds) {
    final progress = PreTranslationTaskManager.instance.chapterProgressFor(
      widget.cid,
      widget.sourceKey,
      eid,
    );
    if (progress != null) {
      final live = PreTranslationTaskManager.instance.livePagesOf(
        widget.cid,
        widget.sourceKey,
        progress,
      );
      if (progress.total > 0) {
        if (live.done >= progress.total) {
          return 'Translated'.tl;
        }
        if (live.processed >= progress.total) {
          return '${live.done}/${progress.total}';
        }
        final pct = ((live.processed / progress.total) * 100)
            .clamp(0, 100)
            .toStringAsFixed(0);
        return '${'Translating'.tl} $pct%';
      }
      return 'Translating'.tl;
    }
    if (translatedIds.contains(eid)) {
      return 'Translated'.tl;
    }
    return null;
  }

  void _selectAllVisible() {
    setState(() {
      _selected.addAll(_visibleIndices);
    });
  }

  void _invertVisible() {
    setState(() {
      for (final index in _visibleIndices) {
        if (!_selected.remove(index)) {
          _selected.add(index);
        }
      }
    });
  }

  void _submit() {
    if (_selected.isEmpty) return;
    final ordered = _selected.toList()..sort();
    final task = widget.finishSelect(ordered);
    if (task != null && mounted) {
      context.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        PreTranslationTaskManager.instance,
        TranslationStore(),
      ]),
      builder: (context, _) {
        final translatedIds = _translatedChapterIds();
        final visible = _visibleIndices;
        final groups = widget.groups;
        return Scaffold(
          appBar: Appbar(
            title: Text('Pre-translate'.tl),
            actions: [
              TextButton(
                onPressed: _selectAllVisible,
                child: Text('Select all'.tl),
              ),
              TextButton(
                onPressed: _invertVisible,
                child: Text('Invert selection'.tl),
              ),
            ],
          ),
          body: Column(
            children: [
              if (groups != null && groups.length > 1)
                SizedBox(
                  height: 44,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    itemCount: groups.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (context, i) {
                      return ChoiceChip(
                        label: Text(groups[i].$1),
                        selected: i == _groupIndex,
                        onSelected: (_) => setState(() => _groupIndex = i),
                      );
                    },
                  ),
                ),
              Expanded(
                child: ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, pos) {
                    final index = visible[pos];
                    final entry = widget.entries[index];
                    final status = _statusLabel(entry.$1, translatedIds);
                    final checked = _selected.contains(index);
                    return CheckboxListTile(
                      value: checked,
                      onChanged: (v) {
                        setState(() {
                          if (v == true) {
                            _selected.add(index);
                          } else {
                            _selected.remove(index);
                          }
                        });
                      },
                      title: Text(
                        entry.$2,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: status == null ? null : Text(status),
                    );
                  },
                ),
              ),
            ],
          ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: FilledButton.icon(
                onPressed: _selected.isEmpty ? null : _submit,
                icon: const Icon(Icons.translate_rounded),
                label: Text(
                  _selected.isEmpty
                      ? 'Start'.tl
                      : '${'Start'.tl} (${_selected.length})',
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
