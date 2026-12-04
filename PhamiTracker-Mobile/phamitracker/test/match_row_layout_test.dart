import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phamitracker/models/game.dart';
import 'package:phamitracker/models/summary.dart';
import 'package:phamitracker/widgets/match_list.dart';

void main() {
  testWidgets('a VALORANT row fits a small phone with a rank up, long K/D/A and the round score', (tester) async {
    tester.view.physicalSize = const Size(320 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final m = MatchEntry(
      time: DateTime(2026, 9, 12, 1, 31),
      delta: 19,
      scoreAfter: 1911, // 1,892 -> 1,911: Ascendant 1 -> Ascendant 2 (starts at 1,900)
      isAdjustment: false,
      matchId: 'm',
      character: 'Killjoy',
      map: 'Split',
      kills: 21,
      deaths: 19,
      assists: 12,
      roundsWon: 13,
      roundsLost: 11,
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: MatchList(game: Game.valorant, matches: [m], onOpen: (_) {}))),
    ));
    expect(tester.takeException(), isNull);
    expect(find.text('KILLJOY · SPLIT'), findsOneWidget); // the whole title, no tag squeezing it
    expect(find.text('21/19/12 · 13–11'), findsOneWidget); // K/D/A and score in full
    expect(find.textContaining('▲ ASCENDANT 2'), findsOneWidget);
  });
}
