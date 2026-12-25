part of 'actions.dart';

class _SelectDownloadChapter extends StatefulWidget {
  const _SelectDownloadChapter(
    this.eps,
    this.downloadedEps, {
    required this.isCurrent,
  });

  final List<String> eps;
  final List<int> downloadedEps;
  final bool Function() isCurrent;

  @override
  State<_SelectDownloadChapter> createState() => _SelectDownloadChapterState();
}

class _SelectDownloadChapterState extends State<_SelectDownloadChapter> {
  List<int> selected = [];
  WindowSelectionTask? _owner;
  NavigatorState? _navigator;
  Object _generation = Object();
  bool _confirming = false;
  final TextEditingController _startController = TextEditingController();
  final TextEditingController _endController = TextEditingController();

  @override
  void dispose() {
    _startController.dispose();
    _endController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A surviving sidebar never adopts a replacement application or window.
    _owner ??= WindowSelectionTask(context);
    _navigator ??= Navigator.of(context);
  }

  @override
  void didUpdateWidget(covariant _SelectDownloadChapter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.eps != widget.eps ||
        oldWidget.downloadedEps != widget.downloadedEps ||
        oldWidget.isCurrent != widget.isCurrent) {
      _generation = Object();
      selected = [];
    }
  }

  bool _canSelect(Object generation) =>
      mounted &&
      identical(generation, _generation) &&
      !_confirming &&
      _owner?.canPresent == true &&
      Navigator.maybeOf(context) == _navigator &&
      widget.isCurrent();

  void _submit(Object generation, List<int> selection) {
    if (!_canSelect(generation)) return;
    _confirming = true;
    try {
      _navigator!.pop<List<int>>(List<int>.unmodifiable(selection));
    } finally {
      _confirming = false;
    }
  }

  void _submitRange(Object generation, int chapterCount, List<int> downloaded) {
    final start = int.tryParse(_startController.text.trim()) ?? 1;
    final end = int.tryParse(_endController.text.trim()) ?? chapterCount;
    final selection = chapterRangeIndices(
      start: start,
      end: end,
      chapterCount: chapterCount,
      downloaded: downloaded,
    );
    if (selection.isEmpty) return;
    _submit(generation, selection);
  }

  @override
  Widget build(BuildContext context) {
    final generation = _generation;
    final active = _canSelect(generation);
    final eps = widget.eps;
    final downloaded = widget.downloadedEps;
    return Scaffold(
      appBar: Appbar(
        title: Text("Download".tl),
        backgroundColor: context.colorScheme.surfaceContainerLow,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: eps.length,
              itemBuilder: (context, i) {
                return CheckboxListTile(
                  title: Text(eps[i]),
                  value: selected.contains(i) || downloaded.contains(i),
                  onChanged: !active || downloaded.contains(i)
                      ? null
                      : (v) {
                          if (!_canSelect(generation)) return;
                          setState(() {
                            if (selected.contains(i)) {
                              selected.remove(i);
                            } else {
                              selected.add(i);
                            }
                          });
                        },
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('chapter-range-start'),
                    controller: _startController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: "Start".tl,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    key: const ValueKey('chapter-range-end'),
                    controller: _endController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      isDense: true,
                      labelText: "End".tl,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: !active
                      ? null
                      : () => _submitRange(generation, eps.length, downloaded),
                  child: Text("Select".tl),
                ),
              ],
            ),
          ),
          Container(
            height: 50,
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: context.colorScheme.outlineVariant),
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 16),
                Expanded(
                  child: TextButton(
                    onPressed: !active
                        ? null
                        : () {
                            final res = <int>[];
                            for (int i = 0; i < eps.length; i++) {
                              if (!downloaded.contains(i)) res.add(i);
                            }
                            _submit(generation, res);
                          },
                    child: Text("Download All".tl),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: FilledButton(
                    onPressed: !active || selected.isEmpty
                        ? null
                        : () {
                            if (selected.isEmpty) return;
                            _submit(generation, selected);
                          },
                    child: Text("Download Selected".tl),
                  ),
                ),
                const SizedBox(width: 16),
              ],
            ),
          ),
          SizedBox(height: MediaQuery.of(context).padding.bottom),
        ],
      ),
    );
  }
}
