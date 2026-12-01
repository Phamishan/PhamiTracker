import 'package:flutter/material.dart';

import '../models/cs2.dart';
import '../models/game.dart';
import '../theme/app_theme.dart';
import 'game_logo.dart';

/// Segmented control for switching games. The selected segment lifts onto a lighter surface.
class GameSwitcher extends StatelessWidget {
  const GameSwitcher({
    super.key,
    required this.selected,
    required this.onChanged,
    this.linked = const {},
    this.onCs2,
    this.cs2Selected = false,
    this.cs2Linked = false,
  });

  final Game selected;
  final ValueChanged<Game> onChanged;

  /// Games with a linked account get a small dot.
  final Set<Game> linked;

  /// Shows a CS2 segment (looked up, not a tracked [Game]) when set.
  final VoidCallback? onCs2;
  final bool cs2Selected;
  final bool cs2Linked;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          for (final game in Game.values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(game),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  height: 40,
                  decoration: BoxDecoration(
                    color: game == selected && !cs2Selected ? AppColors.surfaceHigh : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      GameLogo(game, size: 16, color: game == selected && !cs2Selected ? game.glow : AppColors.textFaint),
                      const SizedBox(width: 8),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            game.shortTitle,
                            style: AppText.label(color: game == selected && !cs2Selected ? AppColors.text : AppColors.textFaint),
                          ),
                        ),
                      ),
                      if (linked.contains(game) && (game != selected || cs2Selected)) ...[
                        const SizedBox(width: 6),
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
          if (onCs2 != null)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onCs2,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  height: 40,
                  decoration: BoxDecoration(
                    color: cs2Selected ? AppColors.surfaceHigh : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.gps_fixed_rounded, size: 16, color: cs2Selected ? cs2Color : AppColors.textFaint),
                      const SizedBox(width: 8),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text('CS2', style: AppText.label(color: cs2Selected ? AppColors.text : AppColors.textFaint)),
                        ),
                      ),
                      if (cs2Linked && !cs2Selected) ...[
                        const SizedBox(width: 6),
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
        ],
      ),
    );
  }
}
