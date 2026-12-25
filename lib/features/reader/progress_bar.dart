import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera_unified/components/effects.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/translations.dart';
import 'package:venera_unified/foundation/widget_utils.dart';
import 'information_text.dart';
import 'top_bar.dart' show readerTopBarMaxWidth;

/// Presentation for progress and actions. The content owner supplies commands.
class ReaderBottomBar extends StatelessWidget {
  const ReaderBottomBar({
    super.key,
    required this.label,
    required this.actions,
    required this.page,
    required this.maxPage,
    required this.reversed,
    required this.isOpen,
    required this.onPageChanged,
    required this.onPrevious,
    required this.onNext,
    this.progressIdentity,
    this.previousTooltip,
    this.nextTooltip,
    this.compact = false,
  });
  static const height = 105.0;

  /// Compact landscape bars drop the 8px spacer so short windows keep more
  /// of the page visible.
  static const compactHeight = 96.0;

  static const _kActionMinWidth = 48.0;

  /// Shared height budget used by both [ReaderBottomBar] and [ReaderScaffold]
  /// (off-screen hide offset, brightness panel anchor, and menu-lock clearance).
  static double resolvedHeight(BuildContext context, {required bool compact}) {
    final base = compact ? compactHeight : height;
    final densityDelta = Theme.of(
      context,
    ).visualDensity.baseSizeAdjustment.dy.clamp(0.0, 16.0).toDouble();
    // Scale the floor with text so content never exceeds the budget shared
    // with ReaderScaffold's hide offset, brightness anchor and menu clearance.
    final textScale = (MediaQuery.textScalerOf(context).scale(16.0) / 16.0)
        .clamp(1.0, 2.0);
    return (base + densityDelta) * textScale;
  }

  final String? label;
  final List<Widget> actions;
  final int page;
  final int maxPage;
  final bool reversed;
  final bool isOpen;
  final ValueChanged<int> onPageChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final Object? progressIdentity;
  final String? previousTooltip, nextTooltip;

  /// Whether the bar renders in the compact landscape layout.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final minBarHeight = resolvedHeight(context, compact: compact);
    Widget child = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minBarHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (!compact) const SizedBox(height: 8),
          if (maxPage > 0)
            Row(
              children: [
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip:
                      previousTooltip ??
                      MaterialLocalizations.of(context).previousPageTooltip,
                  onPressed: onPrevious,
                  icon: const Icon(Icons.first_page),
                ),
                Expanded(
                  child: ReaderProgressSlider(
                    key: ValueKey((progressIdentity, isOpen)),
                    page: page,
                    maxPage: maxPage,
                    reversed: reversed,
                    enabled: isOpen,
                    onChanged: onPageChanged,
                  ),
                ),
                IconButton.filledTonal(
                  tooltip:
                      nextTooltip ??
                      MaterialLocalizations.of(context).nextPageTooltip,
                  onPressed: onNext,
                  icon: const Icon(Icons.last_page),
                ),
                const SizedBox(width: 8),
              ],
            ),
          LayoutBuilder(
            builder: (context, constrains) {
              final labelSize = TextPainter(
                text: TextSpan(
                  text: label ?? '',
                  style: DefaultTextStyle.of(context).style,
                ),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout();
              // Keep the existing 24px badge and 48px actions. When scaled
              // text cannot fit, use the same actions-only layout as phones.
              final small =
                  label == null ||
                  labelSize.height > 20 ||
                  constrains.maxWidth <
                      actions.length * 56 + labelSize.width + 32;
              labelSize.dispose();

              if (!small) {
                return Row(
                  children: [
                    Container(
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(child: Text(label!)),
                    ).paddingLeft(16),
                    const Spacer(),
                    for (var button in actions) button.paddingHorizontal(4),
                    const SizedBox(width: 4),
                  ],
                );
              }

              final needsScroll =
                  actions.isNotEmpty &&
                  constrains.maxWidth < actions.length * _kActionMinWidth;
              if (needsScroll) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(mainAxisSize: MainAxisSize.min, children: actions),
                );
              }

              return Row(
                children: [
                  for (var button in actions)
                    Expanded(child: Center(child: button)),
                ],
              );
            },
          ),
        ],
      ),
    );

    return BlurEffect(
      child: Container(
        decoration: BoxDecoration(
          color: context.colorScheme.surface.toOpacity(0.92),
          border: isOpen
              ? Border(
                  top: BorderSide(
                    color: Colors.grey.toOpacity(0.5),
                    width: 0.5,
                  ),
                )
              : null,
        ),
        padding: EdgeInsets.only(bottom: context.padding.bottom),
        child: Padding(
          padding: EdgeInsets.only(
            left: context.padding.left,
            right: context.padding.right,
          ),
          // ②b 控制岛镜像顶栏写法：与顶栏同一视觉宽度居中。
          // 手机档宽度本来就小于 540，约束不生效，像素无差。
          // 注意：bottomNavigationBar 槽位高度是 loose 的，Align 必须用
          // heightFactor 收成内容高度，否则会撑满剩余高度（center 还会把
          // 内容垂直居中顶出屏，topCenter 也会抬高整个栏改变 tooltip 位置）。
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: readerTopBarMaxWidth),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class ReaderProgressSlider extends StatelessWidget {
  const ReaderProgressSlider({
    super.key,
    required this.page,
    required this.maxPage,
    required this.reversed,
    required this.onChanged,
    this.enabled = true,
  });
  final int page;
  final int maxPage;
  final bool reversed;
  final ValueChanged<int> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final count = maxPage < 1 ? 1 : maxPage;
    final displayPage = page.clamp(1, count);
    final interactive = enabled && count > 1;
    return MergeSemantics(
      child: Semantics(
        label: 'Page'.tl,
        child: Directionality(
          // Reading direction is independent of the interface language.
          textDirection: reversed ? TextDirection.rtl : TextDirection.ltr,
          child: CallbackShortcuts(
            bindings: interactive
                ? {
                    const SingleActivator(LogicalKeyboardKey.home): () =>
                        onChanged(1),
                    const SingleActivator(LogicalKeyboardKey.end): () =>
                        onChanged(count),
                  }
                : const {},
            child: SizedBox(
              height: 48,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 6,
                  trackShape: const RoundedRectSliderTrackShape(),
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 11,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 22,
                  ),
                ),
                child: Slider(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  value: displayPage.toDouble(),
                  min: 1,
                  max: count.toDouble(),
                  divisions: count > 1 ? count - 1 : null,
                  onChanged: interactive
                      ? (value) => onChanged(value.round())
                      : null,
                  semanticFormatterCallback: (value) => 'Page @page'.tlParams({
                    'page': '${value.round()} / $count',
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ReaderPageInfo extends StatelessWidget {
  const ReaderPageInfo({
    super.key,
    required this.page,
    required this.maxPage,
    this.chapterTitle,
  });
  final int page, maxPage;
  final String? chapterTitle;
  @override
  Widget build(BuildContext context) {
    final chapter = chapterTitle;
    final pages = '$page/$maxPage';
    final shortTitle = chapter != null && chapter.characters.length > 8
        ? '${chapter.characters.take(8)}...'
        : chapter;
    return Semantics(
      label: chapter == null ? pages : '$chapter : $pages',
      excludeSemantics: true,
      child: Wrap(
        spacing: 4,
        alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (shortTitle != null) ReaderInformationText(text: '$shortTitle :'),
          // A chapter title must never ellipsize the actual page numbers.
          ReaderInformationText(text: pages, maxLines: null),
        ],
      ),
    );
  }
}
