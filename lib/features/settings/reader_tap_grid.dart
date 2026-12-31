import 'package:flutter/material.dart';
import 'package:venera_unified/foundation/context.dart';
import 'package:venera_unified/foundation/tap_grid.dart';
import 'package:venera_unified/foundation/translations.dart';

import 'settings_search_scope.dart';

/// A single illustrative manga page behind the independent interactive grid.
class _TapGridComicBackdrop extends StatelessWidget {
  const _TapGridComicBackdrop({required this.colors});

  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/reader/tap_grid_preview.webp',
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          filterQuality: FilterQuality.medium,
        ),
        // Keep controls clearly legible while retaining a continuous comic page.
        ColoredBox(
          color: colors.surface.withValues(
            alpha: colors.brightness == Brightness.dark ? 0.70 : 0.16,
          ),
        ),
      ],
    );
  }
}

typedef TapGridTransform = TapGridProfile? Function(TapGridProfile current);

class ReaderTapGridSetting extends StatelessWidget {
  const ReaderTapGridSetting({
    super.key,
    required this.profile,
    required this.defaultProfile,
    required this.onEdit,
  });

  final TapGridProfile? profile;
  final TapGridProfile defaultProfile;
  final ValueChanged<TapGridTransform> onEdit;

  String _label(TapGridAction action) => switch (action) {
    TapGridAction.prev => 'Previous page'.tl,
    TapGridAction.next => 'Next page'.tl,
    TapGridAction.toolbar => 'Toggle toolbar'.tl,
    TapGridAction.none => 'No action'.tl,
  };

  IconData _icon(TapGridAction action) => switch (action) {
    TapGridAction.prev => Icons.skip_previous_outlined,
    TapGridAction.next => Icons.skip_next_outlined,
    TapGridAction.toolbar => Icons.menu,
    TapGridAction.none => Icons.block_outlined,
  };

  @override
  Widget build(BuildContext context) {
    final enabled = profile?.enabled == true;
    final current = profile ?? defaultProfile;
    final colors = context.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          title: SettingsHighlightedText(text: 'Custom tap grid'.tl),
          trailing: Switch(
            key: const ValueKey('tap-grid-enabled'),
            value: enabled,
            onChanged: (value) => onEdit((latest) => latest.withEnabled(value)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                (enabled
                        ? 'Tap a region to edit. Overrides Page turn mode, including Off.'
                        : 'Grid preview is not active. Turn it on or edit a region to use this layout.')
                    .tl,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _preview(context, current),
              const SizedBox(height: 8),
              Center(
                child: Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(
                      Icons.remove_rounded,
                      size: 16,
                      color: colors.onSurfaceVariant,
                    ),
                    Text(
                      'No action'.tl,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Keep at least one toolbar cell.'.tl,
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 0,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.tonal(
                    onPressed: () =>
                        onEdit((_) => TapGridProfile.antiAccidental()),
                    child: Text('Anti-accidental tap preset'.tl),
                  ),
                  TextButton(
                    onPressed: () => onEdit((_) => defaultProfile),
                    child: Text('Restore default grid'.tl),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _preview(BuildContext context, TapGridProfile current) {
    final colors = context.colorScheme;
    final landscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.clamp(
          0.0,
          landscape ? 336.0 : 244.0,
        );
        // Keep equal physical thirds, including when labels use a large text scale.
        final labelHeight = MediaQuery.textScalerOf(context).scale(12) * 2.6;
        final minHeight = 3 * (labelHeight + 34);
        final height = (width * (landscape ? 0.8 : 1.5)).clamp(
          minHeight,
          double.infinity,
        );
        final radius = BorderRadius.circular(12);
        final lineColor = colors.onSurface.withValues(alpha: 0.29);
        return Center(
          child: SizedBox(
            key: const ValueKey('tap-grid-preview'),
            width: width,
            height: height,
            child: ClipRRect(
              borderRadius: radius,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  IgnorePointer(child: _TapGridComicBackdrop(colors: colors)),
                  Material(
                    type: MaterialType.transparency,
                    child: Column(
                      children: [
                        for (var row = 0; row < 3; row++)
                          Expanded(
                            child: Row(
                              children: [
                                for (var col = 0; col < 3; col++)
                                  Expanded(
                                    child: _cell(
                                      context,
                                      current,
                                      row * 3 + col,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  IgnorePointer(
                    child: Stack(
                      children: [
                        for (var i = 1; i <= 2; i++) ...[
                          Positioned(
                            left: width * i / 3,
                            top: 0,
                            bottom: 0,
                            child: ColoredBox(
                              color: lineColor,
                              child: const SizedBox(width: 1),
                            ),
                          ),
                          Positioned(
                            top: height * i / 3,
                            left: 0,
                            right: 0,
                            child: ColoredBox(
                              color: lineColor,
                              child: const SizedBox(height: 1),
                            ),
                          ),
                        ],
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: radius,
                              border: Border.all(color: colors.outline),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _cell(BuildContext context, TapGridProfile current, int index) {
    final action = current.actions[index];
    final colors = context.colorScheme;
    final isToolbar = action == TapGridAction.toolbar;
    final isNone = action == TapGridAction.none;
    final foreground = isToolbar ? colors.onPrimaryContainer : colors.onSurface;
    return PopupMenuButton<TapGridAction>(
      key: ValueKey('tap-grid-cell-$index'),
      tooltip: '${index + 1}: ${_label(action)}',
      initialValue: action,
      itemBuilder: (_) => [
        for (final choice in TapGridAction.values)
          PopupMenuItem(
            value: choice,
            enabled: current.withAction(index, choice) != null,
            child: Text(_label(choice)),
          ),
      ],
      onSelected: (choice) {
        onEdit((latest) => latest.withAction(index, choice)?.withEnabled(true));
      },
      child: Ink(
        color: isToolbar
            ? colors.primary.withValues(alpha: 0.10)
            : Colors.transparent,
        child: SizedBox.expand(
          child: Center(
            child: ExcludeSemantics(
              child: Padding(
                padding: const EdgeInsets.all(3),
                child: isNone
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface.withValues(alpha: 0.77),
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: Icon(
                            Icons.remove_rounded,
                            size: 17,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      )
                    : DecoratedBox(
                        decoration: BoxDecoration(
                          color: isToolbar
                              ? colors.primaryContainer.withValues(alpha: 0.94)
                              : colors.surface.withValues(alpha: 0.88),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 5,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(_icon(action), size: 20, color: foreground),
                              const SizedBox(height: 2),
                              Text(
                                isToolbar ? 'Toolbar'.tl : _label(action),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: foreground,
                                      fontWeight: isToolbar
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                    ),
                              ),
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
