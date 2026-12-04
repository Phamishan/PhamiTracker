import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phamitracker/models/game.dart';
import 'package:phamitracker/widgets/game_switcher.dart';

Widget _app(Widget child, {double width = 390}) => MaterialApp(
      home: Scaffold(body: Center(child: SizedBox(width: width, child: child))),
    );

/// The tabs' names in the order they're shown (each has its name as a tooltip).
List<String> _order(WidgetTester tester) =>
    tester.widgetList<Tooltip>(find.byType(Tooltip)).map((t) => t.message!).toList();

void main() {
  testWidgets('only the selected game shows its name; the others are logos', (tester) async {
    await tester.pumpWidget(_app(GameSwitcher(selected: Game.valorant, onChanged: (_) {}, onCs2: () {})));
    await tester.pumpAndSettle();
    expect(find.text('VALORANT'), findsOneWidget);
    expect(find.text('APEX'), findsNothing);
    expect(find.text('LOL'), findsNothing);
    expect(find.text('CS2'), findsNothing);
    expect(_order(tester), ['APEX', 'VALORANT', 'LOL', 'CS2']);
  });

  testWidgets('home: linked games first, the rest after', (tester) async {
    await tester.pumpWidget(_app(GameSwitcher(
      selected: Game.apex,
      onChanged: (_) {},
      linked: const {Game.lol, Game.apex},
      onCs2: () {},
      cs2Linked: true,
      linkedFirst: true,
    )));
    await tester.pumpAndSettle();
    expect(_order(tester), ['APEX', 'LOL', 'CS2', 'VALORANT']);
  });

  testWidgets('tapping a logo switches, and nothing overflows on a small phone', (tester) async {
    Game? picked;
    var cs2 = false;
    await tester.pumpWidget(_app(
      GameSwitcher(selected: Game.valorant, onChanged: (g) => picked = g, onCs2: () => cs2 = true),
      width: 320,
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('LOL'));
    expect(picked, Game.lol);
    await tester.tap(find.byTooltip('CS2'));
    expect(cs2, isTrue);
  });
}
