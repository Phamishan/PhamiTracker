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

/// Switching games. The selected game shows its logo and name, sized to fit, and the others
/// only their logo, centred in equal slots; the selection slides over and widens. With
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

  /// The narrowest a logo-only tab gets.
  static const _iconWidth = 44.0;
  static const _height = 40.0;
  static const _logo = 16.0;
  static const _gap = 8.0;
  static const _pad = 16.0;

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
          logo: (color) => Cs2Logo(size: 18, color: color), // a figure, so a touch bigger to read the same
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
          // The selected tab is as wide as its logo + name; the others share the rest evenly,
          // so the logos sit centred in equal slots.
          final selectedTab = tabs.firstWhere((t) => t.key == selectedKey, orElse: () => tabs.first);
          final name = TextPainter(
            text: TextSpan(text: selectedTab.name, style: AppText.label(color: AppColors.text)),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout();
          final others = tabs.length - 1;
          final wide = (_logo + _gap + name.width + _pad * 2)
              .clamp(_iconWidth, constraints.maxWidth - _iconWidth * others)
              .toDouble();
          final narrow = others == 0 ? 0.0 : (constraints.maxWidth - wide) / others;
          return Row(
            children: [
              for (final tab in tabs) _segment(tab, tab.key == selectedKey, selectedWidth: wide, width: narrow),
            ],
          );
        },
      ),
    );
  }

  Widget _segment(_Tab tab, bool isSelected, {required double selectedWidth, required double width}) {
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
            width: isSelected ? selectedWidth : width,
            height: _height,
            decoration: BoxDecoration(
              color: isSelected ? AppColors.surfaceHigh : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
            ),
            child: ClipRect(
              // minWidth 0 so the content keeps its own width and stays centred while the tab animates.
              child: OverflowBox(
                minWidth: 0,
                maxWidth: double.infinity,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The linked dot sits on the logo's corner, so it doesn't push the logo off-centre.
                    Stack(
                      clipBehavior: Clip.none,
                      children: [
                        tab.logo(iconColor),
                        if (tab.linked && !isSelected)
                          Positioned(
                            right: -7,
                            top: -3,
                            child: Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(color: AppColors.gain, shape: BoxShape.circle),
                            ),
                          ),
                      ],
                    ),
                    // The name only on the selected tab (fades in as it widens).
                    AnimatedSize(
                      duration: const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      child: isSelected
                          ? Padding(
                              padding: const EdgeInsets.only(left: _gap),
                              child: Text(tab.name, maxLines: 1, style: AppText.label(color: AppColors.text)),
                            )
                          : const SizedBox.shrink(),
                    ),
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
