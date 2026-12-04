import 'package:flutter/material.dart';

import '../models/cs2.dart';
import '../models/game.dart';
import '../theme/app_theme.dart';
import 'game_logo.dart';

/// One tab in the switcher: a tracked game, or CS2 (looked up, not a [Game]).
class _Tab {
  const _Tab({required this.key, required this.name, required this.logo, required this.color, required this.linked, required this.onTap});

  final String key;
  final String name;
  final Widget Function(Color color) logo;
  final Color color;
  final bool linked;
  final VoidCallback onTap;
}

/// Switching games. The selected game shows its logo and name and the others only their logo,
/// so it stays roomy with many games; the selection slides over and widens. With
/// [linkedFirst], your linked games come first and the rest after, dimmed.
class GameSwitcher extends StatelessWidget {
  const GameSwitcher({
    super.key,
    required this.selected,
    required this.onChanged,
    this.linked = const {},
    this.onCs2,
    this.cs2Selected = false,
    this.cs2Linked = false,
    this.linkedFirst = false,
  });

  final Game selected;
  final ValueChanged<Game> onChanged;

  /// Games with a linked account get a small dot.
  final Set<Game> linked;

  /// Shows a CS2 tab (looked up, not a tracked [Game]) when set.
  final VoidCallback? onCs2;
  final bool cs2Selected;
  final bool cs2Linked;

  /// Linked games first, unlinked ones after (the home screen). Otherwise a fixed order.
  final bool linkedFirst;

  /// A tab that isn't selected: just the logo.
  static const _iconWidth = 52.0;
  static const _height = 40.0;

  List<_Tab> get _tabs {
    final tabs = [
      for (final game in Game.values)
        _Tab(
          key: game.id,
          name: game.shortTitle,
          logo: (color) => GameLogo(game, size: 16, color: color),
          color: game.glow,
          linked: linked.contains(game),
          onTap: () => onChanged(game),
        ),
      if (onCs2 != null)
        _Tab(
          key: 'cs2',
          name: 'CS2',
          logo: (color) => Icon(Icons.gps_fixed_rounded, size: 16, color: color),
          color: cs2Color,
          linked: cs2Linked,
          onTap: onCs2!,
        ),
    ];
    if (!linkedFirst) return tabs;
    // Stable: keeps the usual order within linked and within unlinked.
    return [...tabs.where((t) => t.linked), ...tabs.where((t) => !t.linked)];
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    final selectedKey = cs2Selected ? 'cs2' : selected.id;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(18)),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // The selected tab gets everything the logo-only ones don't use.
          final wide = (constraints.maxWidth - _iconWidth * (tabs.length - 1)).clamp(_iconWidth, double.infinity);
          return Row(
            children: [
              for (final tab in tabs) _segment(tab, tab.key == selectedKey, wide),
            ],
          );
        },
      ),
    );
  }

  Widget _segment(_Tab tab, bool isSelected, double wide) {
    // Unlinked games are dimmed when linked ones come first.
    final dimmed = linkedFirst && !tab.linked && !isSelected;
    final iconColor = isSelected ? tab.color : (dimmed ? AppColors.textFaint.withValues(alpha: 0.45) : AppColors.textFaint);
    return Tooltip(
      message: tab.name,
      child: Semantics(
        button: true,
        selected: isSelected,
        label: tab.name,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: tab.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            width: isSelected ? wide : _iconWidth,
            height: _height,
            decoration: BoxDecoration(
              color: isSelected ? AppColors.surfaceHigh : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: ClipRect(
              child: OverflowBox(
                maxWidth: double.infinity,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    tab.logo(iconColor),
                    // The name only on the selected tab (fades in as it widens).
                    AnimatedSize(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      child: isSelected
                          ? Padding(
                              padding: const EdgeInsets.only(left: 8),
                              child: Text(tab.name, maxLines: 1, style: AppText.label(color: AppColors.text)),
                            )
                          : const SizedBox.shrink(),
                    ),
                    if (tab.linked && !isSelected) ...[
                      const SizedBox(width: 5),
                      Container(
                        width: 5,
                        height: 5,
                        decoration: const BoxDecoration(color: AppColors.gain, shape: BoxShape.circle),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
