import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../models/cs2.dart';
import '../models/game.dart';

/// The game's logo, tinted to [color].
class GameLogo extends StatelessWidget {
  const GameLogo(this.game, {super.key, this.size = 18, required this.color});

  final Game game;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SvgPicture.string(
      game.logoSvg,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
    );
  }
}

/// The CS2 (Counter-Strike) logo, tinted to [color]. CS2 isn't a tracked [Game], so it has its own.
class Cs2Logo extends StatelessWidget {
  const Cs2Logo({super.key, this.size = 18, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SvgPicture.string(
        cs2LogoSvg,
        width: size,
        height: size,
        colorFilter: ColorFilter.mode(color, BlendMode.srcIn),
      );
}
