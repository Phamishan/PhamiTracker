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

  testWidgets('the selected tab fits its name and the other logos sit centred in equal slots', (tester) async {
    await tester.pumpWidget(_app(GameSwitcher(
      selected: Game.apex,
      onChanged: (_) {},
      linked: const {Game.apex, Game.valorant},
      onCs2: () {},
      cs2Linked: true,
    )));
    await tester.pumpAndSettle();
    final tabs = find.byType(Tooltip);
    final rects = [for (var i = 0; i < 4; i++) tester.getRect(tabs.at(i))];
    // APEX's slot is no wider than it needs (well under half the bar).
    expect(rects[0].width, lessThan(390 / 2));
    // The others are the same width.
    expect(rects[1].width, closeTo(rects[2].width, 0.5));
    expect(rects[2].width, closeTo(rects[3].width, 0.5));
    // The APEX name is centred in its slot, not pushed to the left.
    final label = tester.getRect(find.text('APEX'));
    final logo = tester.getRect(find.descendant(of: tabs.at(0), matching: find.byType(Stack)).first);
    final content = logo.expandToInclude(label);
    expect(content.center.dx, closeTo(rects[0].center.dx, 1));
    // Each logo is centred in its slot, even with a linked dot.
    for (var i = 1; i < 4; i++) {
      final icon = tester.getRect(find.descendant(of: tabs.at(i), matching: find.byType(Stack)).first);
      expect(icon.center.dx, closeTo(rects[i].center.dx, 1));
    }
  });
}
