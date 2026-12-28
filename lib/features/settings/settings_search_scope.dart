import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:venera_unified/foundation/translations.dart';

import 'settings_search_index.dart';

const double _kSettingsSearchCacheExtent = 10000;
const double _kSettingsJumpTopGap = 24;

/// One-shot target instructing the destination settings page to jump to a
/// matched setting tile after navigation.
class SettingsSearchTarget {
  SettingsSearchTarget({
    required this.categoryIndex,
    required this.titleKey,
    required this.token,
    this.onHandled,
  });

  final int categoryIndex;
  final String titleKey;
  final int token;
  VoidCallback? onHandled;
  bool _handled = false;

  bool get isHandled => _handled;

  bool claim() {
    if (_handled) return false;
    _handled = true;
    onHandled?.call();
    return true;
  }

  void expire() {
    if (_handled) return;
    _handled = true;
    onHandled?.call();
  }
}

/// Identifies the category index for descendant [SettingsHighlightedText]
/// widgets so search jumps and alias highlights stay scoped to their category.
class SettingsCategoryScope extends InheritedWidget {
  const SettingsCategoryScope({
    super.key,
    required this.categoryIndex,
    required super.child,
  });

  final int categoryIndex;

  static int? maybeOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<SettingsCategoryScope>()
        ?.categoryIndex;
  }

  @override
  bool updateShouldNotify(SettingsCategoryScope oldWidget) =>
      categoryIndex != oldWidget.categoryIndex;
}

/// Propagates the active settings search query, jump target, and alias-matched
/// titles into settings detail pages and popups.
class SettingsSearchScope extends InheritedWidget {
  const SettingsSearchScope({
    super.key,
    required this.query,
    this.target,
    this.aliasMatchedTitles = const {},
    required super.child,
  });

  final String query;
  final SettingsSearchTarget? target;
  final Map<int, Set<String>> aliasMatchedTitles;

  static SettingsSearchScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<SettingsSearchScope>();
  }

  static String queryOf(BuildContext context) {
    return maybeOf(context)?.query ?? '';
  }

  static double? cacheExtentOf(BuildContext context) {
    final target = maybeOf(context)?.target;
    return (target != null && !target.isHandled)
        ? _kSettingsSearchCacheExtent
        : null;
  }

  static bool isAliasMatchedTitle(BuildContext context, String text) {
    final scope = maybeOf(context);
    if (scope == null || scope.aliasMatchedTitles.isEmpty) return false;
    final categoryIndex = SettingsCategoryScope.maybeOf(context);
    if (categoryIndex == null) return false;
    return scope.aliasMatchedTitles[categoryIndex]?.contains(text) ?? false;
  }

  @override
  bool updateShouldNotify(SettingsSearchScope oldWidget) =>
      query != oldWidget.query ||
      target?.token != oldWidget.target?.token ||
      target?.isHandled != oldWidget.target?.isHandled ||
      !identical(aliasMatchedTitles, oldWidget.aliasMatchedTitles);
}

List<String> _splitSearchTokens(String query) {
  return query
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
}

Set<int> collectHighlightIndices(String text, String query) {
  final tokens = _splitSearchTokens(query);
  if (tokens.isEmpty || text.isEmpty) return const {};
  final lower = text.toLowerCase();
  final indices = <int>{};
  for (final token in tokens) {
    var start = 0;
    while (true) {
      final pos = lower.indexOf(token, start);
      if (pos < 0) break;
      for (var i = pos; i < pos + token.length; i++) {
        indices.add(i);
      }
      start = pos + token.length;
    }
  }
  return indices;
}

/// Maps each category index to localized titles that matched via English key,
/// category name, or keyword alias without a direct substring match in the
/// localized title itself.
Map<int, Set<String>> collectAliasMatchedTitles(
  List<SettingsSearchEntry> entries,
  String query,
) {
  final map = <int, Set<String>>{};
  for (final entry in entries) {
    final localized = entry.title.tl;
    if (collectHighlightIndices(localized, query).isNotEmpty) continue;
    map.putIfAbsent(entry.category, () => <String>{}).add(localized);
  }
  return map;
}

/// Renders setting text with orange search-match highlighting and automatically
/// scrolls itself into view when targeted by [SettingsSearchScope].
class SettingsHighlightedText extends StatefulWidget {
  const SettingsHighlightedText({
    super.key,
    required this.text,
    this.query,
    this.highlightAll = false,
    this.style,
    this.maxLines,
    this.overflow,
    this.softWrap,
  });

  final String text;
  final String? query;
  final bool highlightAll;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool? softWrap;

  @override
  State<SettingsHighlightedText> createState() =>
      _SettingsHighlightedTextState();
}

class _SettingsHighlightedTextState extends State<SettingsHighlightedText> {
  int? _scheduledTargetToken;

  void _scheduleJumpIfNeeded(SettingsSearchScope? scope) {
    final target = scope?.target;
    if (target == null || target.isHandled) return;
    final categoryIndex = SettingsCategoryScope.maybeOf(context);
    if (categoryIndex != null && categoryIndex != target.categoryIndex) {
      return;
    }
    if (widget.text != target.titleKey.tl) return;
    if (_scheduledTargetToken == target.token) return;
    _scheduledTargetToken = target.token;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentScope = context
          .getInheritedWidgetOfExactType<SettingsSearchScope>();
      final currentTarget = currentScope?.target;
      if (currentTarget == null ||
          currentTarget.token != target.token ||
          currentTarget.isHandled) {
        return;
      }
      final scrollable = Scrollable.maybeOf(context);
      final renderObject = context.findRenderObject();
      if (scrollable == null ||
          renderObject == null ||
          !renderObject.attached ||
          !scrollable.position.hasContentDimensions) {
        _scheduledTargetToken = null;
        _scheduleJumpIfNeeded(currentScope);
        return;
      }
      final viewport = RenderAbstractViewport.maybeOf(renderObject);
      if (viewport == null) {
        _scheduledTargetToken = null;
        _scheduleJumpIfNeeded(currentScope);
        return;
      }
      final revealed = viewport.getOffsetToReveal(renderObject, 0.0);
      if (!revealed.offset.isFinite) {
        _scheduledTargetToken = null;
        return;
      }
      if (!currentTarget.claim()) return;

      final topInset =
          MediaQuery.paddingOf(context).top +
          kToolbarHeight +
          _kSettingsJumpTopGap;
      final position = scrollable.position;
      final desired = (revealed.offset - topInset).clamp(
        position.minScrollExtent,
        position.maxScrollExtent,
      );
      if ((position.pixels - desired).abs() > 0.5) {
        position.jumpTo(desired);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.query != null) return;
    _scheduleJumpIfNeeded(SettingsSearchScope.maybeOf(context));
  }

  @override
  void didUpdateWidget(covariant SettingsHighlightedText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _scheduleJumpIfNeeded(
        context.getInheritedWidgetOfExactType<SettingsSearchScope>(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final effectiveQuery = widget.query ?? SettingsSearchScope.queryOf(context);
    final indices = collectHighlightIndices(widget.text, effectiveQuery);
    final highlightWhole =
        widget.highlightAll ||
        (indices.isEmpty &&
            widget.query == null &&
            SettingsSearchScope.isAliasMatchedTitle(context, widget.text));

    if (indices.isEmpty && !highlightWhole) {
      return Text(
        widget.text,
        style: widget.style,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
        softWrap: widget.softWrap,
      );
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final highlightColor = isDark
        ? Colors.orange.shade400
        : Colors.orange.shade800;
    final highlightStyle = (widget.style ?? const TextStyle()).copyWith(
      color: highlightColor,
      fontWeight: FontWeight.w700,
      backgroundColor: Colors.orange.withValues(alpha: 0.18),
    );

    if (highlightWhole) {
      return Text(
        widget.text,
        style: highlightStyle,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
        softWrap: widget.softWrap,
      );
    }

    final spans = <InlineSpan>[];
    var runStart = 0;
    var runHighlighted = indices.contains(0);
    for (var i = 1; i < widget.text.length; i++) {
      final isHighlighted = indices.contains(i);
      if (isHighlighted != runHighlighted) {
        spans.add(
          TextSpan(
            text: widget.text.substring(runStart, i),
            style: runHighlighted ? highlightStyle : null,
          ),
        );
        runStart = i;
        runHighlighted = isHighlighted;
      }
    }
    spans.add(
      TextSpan(
        text: widget.text.substring(runStart),
        style: runHighlighted ? highlightStyle : null,
      ),
    );

    return Text.rich(
      TextSpan(style: widget.style, children: spans),
      maxLines: widget.maxLines,
      overflow: widget.overflow ?? TextOverflow.clip,
      softWrap: widget.softWrap,
    );
  }
}
