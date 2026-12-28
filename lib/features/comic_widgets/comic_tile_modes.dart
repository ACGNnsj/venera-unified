part of 'comic_tile.dart';

extension _ComicTileModes on ComicTile {
  Widget _buildBriefMode(BuildContext context, ComicTileState state) {
    return LayoutBuilder(
      builder: (context, constraints) {
        Widget image = Container(
          decoration: BoxDecoration(
            color: context.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.toOpacity(0.2),
                blurRadius: 2,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: buildImage(context),
        );

        if (heroID != null) {
          image = Hero(tag: "cover$heroID", child: image);
        }

        return ClickInkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _onTap,
          onLongPress: enableLongPressed ? () => _onLongPressed(context) : null,
          onSecondaryTapDown: enableContextMenu
              ? (detail) => onSecondaryTap(detail, context)
              : null,
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(child: image),
                    Align(
                      alignment: Alignment.bottomRight,
                      child: (() {
                        final subtitle = comic.subtitle
                            ?.replaceAll('\n', '')
                            .trim();
                        final description = state.descriptionOverride == null
                            ? comic.description
                            : state.historyCompactDescription ??
                                  state.descriptionOverride!;
                        final text = description.isNotEmpty
                            ? description.split('|').join('\n')
                            : (subtitle?.isNotEmpty == true ? subtitle : null);
                        final fortSize = constraints.maxWidth < 80
                            ? 8.0
                            : constraints.maxWidth < 150
                            ? 10.0
                            : 12.0;

                        if (text == null) {
                          return const SizedBox();
                        }

                        var children = <Widget>[];
                        var lines = text.split('\n');
                        lines.removeWhere((e) => e.trim().isEmpty);
                        if (lines.length > 3) {
                          lines = lines.sublist(0, 3);
                        }
                        for (var line in lines) {
                          children.add(
                            Container(
                              margin: const EdgeInsets.fromLTRB(2, 0, 2, 2),
                              padding: constraints.maxWidth < 80
                                  ? const EdgeInsets.fromLTRB(3, 1, 3, 1)
                                  : constraints.maxWidth < 150
                                  ? const EdgeInsets.fromLTRB(4, 2, 4, 2)
                                  : const EdgeInsets.fromLTRB(5, 2, 5, 2),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(8),
                                color: Colors.black.toOpacity(0.5),
                              ),
                              constraints: BoxConstraints(
                                maxWidth: constraints.maxWidth,
                              ),
                              child: Text(
                                line.displayText,
                                style: TextStyle(
                                  fontWeight: FontWeight.w500,
                                  fontSize: fortSize,
                                  color: Colors.white,
                                ),
                                textAlign: TextAlign.right,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          );
                        }
                        final labels = Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: children,
                        );
                        if (state.descriptionOverride == null) return labels;
                        final tooltip =
                            state.historyTooltipDescription ??
                            state.descriptionOverride!;
                        return Tooltip(
                          message: tooltip,
                          child: Semantics(
                            label: tooltip,
                            excludeSemantics: true,
                            child: labels,
                          ),
                        );
                      })(),
                    ),
                    // Top-right for the same reason as detailed mode: the outer
                    // Stack's status badges own the top-left corner.
                    if (_isCollection)
                      Positioned(
                        right: 4,
                        top: 4,
                        child: _buildCollectionMarker(
                          size: constraints.maxWidth < 80 ? 10 : 13,
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                child: Text(
                  comic.title.replaceAll('\n', '').displayText,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: const TextStyle(fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ).paddingHorizontal(6).paddingVertical(8),
        );
      },
    );
  }

  Widget _buildGalleryMode(BuildContext context, ComicTileState state) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 88;
        final titleScaler = galleryProgress == null
            ? null
            : MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5);
        final titleHeight = titleScaler == null
            ? (compact ? 24.0 : 36.0)
            : titleScaler.scale(13) * 2.9 + 4;
        Widget image = Container(
          decoration: BoxDecoration(
            color: context.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.toOpacity(0.16),
                blurRadius: 2,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: buildImage(context),
        );

        if (heroID != null) {
          image = Hero(tag: 'cover$heroID', child: image);
        }

        return ClickInkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: _onTap,
          onLongPress: enableLongPressed ? () => _onLongPressed(context) : null,
          onSecondaryTapDown: enableContextMenu
              ? (detail) => onSecondaryTap(detail, context)
              : null,
          child: Padding(
            padding: compact
                ? const EdgeInsets.fromLTRB(4, 5, 4, 4)
                : const EdgeInsets.fromLTRB(6, 8, 6, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _isCollection
                      ? Stack(
                          children: [
                            image,
                            Positioned(
                              right: 4,
                              top: 4,
                              child: _buildCollectionMarker(
                                size: compact ? 10 : 13,
                              ),
                            ),
                          ],
                        )
                      : image,
                ),
                SizedBox(height: compact ? 3 : 5),
                SizedBox(
                  height: titleHeight,
                  child: Text(
                    comic.title.replaceAll('\n', '').displayText,
                    textScaler: titleScaler,
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: compact ? 10 : 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (galleryProgress case final progress?
                    when progress.isNotEmpty)
                  SizedBox(
                    height: ComicTile.galleryProgressHeight(context),
                    child: FittedBox(
                      alignment: AlignmentDirectional.topStart,
                      fit: BoxFit.scaleDown,
                      child: _ReadingProgressBadge(
                        state.descriptionOverride ?? comic.description,
                        compactDescription:
                            state.historyCompactDescription ?? progress,
                        tooltip: state.historyTooltipDescription,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  List<String> _splitText(String text) {
    // split text by comma, brackets
    var words = <String>[];
    var buffer = StringBuffer();
    var inBracket = false;
    String? prevBracket;
    for (var i = 0; i < text.length; i++) {
      var c = text[i];
      if (c == '[' || c == '(') {
        if (inBracket) {
          buffer.write(c);
        } else {
          if (buffer.isNotEmpty) {
            words.add(buffer.toString().trim());
            buffer.clear();
          }
          inBracket = true;
          prevBracket = c;
        }
      } else if (c == ']' || c == ')') {
        if (prevBracket == '[' && c == ']' || prevBracket == '(' && c == ')') {
          if (buffer.isNotEmpty) {
            words.add(buffer.toString().trim());
            buffer.clear();
          }
          inBracket = false;
        } else {
          buffer.write(c);
        }
      } else if (c == ',') {
        if (inBracket) {
          buffer.write(c);
        } else {
          words.add(buffer.toString().trim());
          buffer.clear();
        }
      } else {
        buffer.write(c);
      }
    }
    if (buffer.isNotEmpty) {
      words.add(buffer.toString().trim());
    }
    words.removeWhere((element) => element == "");
    words = words.toSet().toList();
    return words;
  }
}

class _BlockComicDialog extends StatefulWidget {
  const _BlockComicDialog({
    required this.words,
    required this.tags,
    required this.ownerCurrent,
    this.onBlocked,
  });
  final List<String> words, tags;
  final bool Function() ownerCurrent;
  final VoidCallback? onBlocked;
  @override
  State<_BlockComicDialog> createState() => _BlockComicDialogState();
}

class _BlockComicDialogState extends SettingsSaveState<_BlockComicDialog> {
  final _words = <String>[];
  final _settings = KeywordSettingsStore(
    readSettings: () => appdata.settings,
    updateSettings: (change) => appdata.updateSettings(change),
  );

  void _block() {
    if (!acceptsSettingsChanges ||
        savingSettings ||
        hasSettingsSaveError ||
        _words.isEmpty ||
        !widget.ownerCurrent()) {
      return;
    }
    final rules = List<KeywordRule>.unmodifiable([
      for (final word in _words)
        KeywordRule.suggested(word, tag: widget.tags.contains(word)),
    ]);
    final callback = widget.onBlocked;
    saveSetting(
      BlockedKeywordList.comics,
      () => _settings.blockRules(BlockedKeywordList.comics, rules),
      onSaved: () {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted ||
              !acceptsSettingsChanges ||
              !NavigationAdmission.allows(context) ||
              ModalRoute.of(context)?.isCurrent != true) {
            return;
          }
          if (widget.ownerCurrent()) {
            context.showMessage(message: 'Blocked'.tl);
            callback?.call();
          }
          if (mounted) leaveSettings();
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) => protectSettings(
    ContentDialog(
      title: 'Block'.tl,
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.max(0, math.min(400, context.height - 136)),
        ),
        child: SingleChildScrollView(
          child: AbsorbPointer(
            absorbing: savingSettings || hasSettingsSaveError,
            child: ExcludeFocus(
              excluding: savingSettings || hasSettingsSaveError,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'New tags use Exact tag; short English abbreviations use Whole word. Existing rules are kept. Edit rules in Keyword blocking.'
                        .tl,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    runSpacing: 8,
                    spacing: 8,
                    children: [
                      for (final word in widget.words)
                        if (word.trim().isNotEmpty)
                          OptionChip(
                            text: widget.tags.contains(word)
                                ? word.translateTagIfNeed
                                : word,
                            isSelected: _words.contains(word),
                            onTap: () {
                              if (savingSettings || hasSettingsSaveError) {
                                return;
                              }
                              setState(() {
                                if (!_words.remove(word)) _words.add(word);
                              });
                            },
                          ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ).paddingHorizontal(16),
      ),
      actions: [
        settingsSaveStatus,
        FilledButton(
          onPressed: savingSettings || hasSettingsSaveError || _words.isEmpty
              ? null
              : _block,
          child: Text('Block'.tl),
        ),
      ],
    ),
  );
}
