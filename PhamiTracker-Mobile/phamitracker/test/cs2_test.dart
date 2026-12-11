import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phamitracker/models/cs2.dart';
import 'package:phamitracker/models/game.dart';
import 'package:phamitracker/pages/cs2_page.dart';
import 'package:phamitracker/pages/home_page.dart';
import 'package:phamitracker/pages/search_page.dart';
import 'package:phamitracker/services/app_state.dart';
import 'package:phamitracker/services/tracker_api.dart';
import 'package:phamitracker/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _steam = '76561198012345678';

final _leetify = {
  'source': 'leetify',
  'id': _steam,
  'steam64': _steam,
  'name': 'Phami',
  'url': 'https://leetify.com/app/profile/$_steam',
  'winrate': 0.54,
  'totalMatches': 812,
  'premier': 15230,
  'faceitLevel': 7,
  'faceitElo': 1534,
  'wingman': 12,
  'competitive': [
    {'map': 'Mirage', 'rank': 15},
  ],
  'ratings': {'aim': 78.4, 'positioning': 61.2, 'utility': 55},
  'matches': [
    {
      'id': 'm-2',
      'finishedAt': DateTime(2026, 11, 30, 21).millisecondsSinceEpoch,
      'kind': 'premier',
      'map': 'Ancient',
      'outcome': 'win',
      'score': [13, 9],
      'rank': 15230,
    },
  ],
};

final _faceit = {
  'source': 'faceit',
  'id': 'pid-p',
  'steam64': _steam,
  'name': 'PH4M1',
  'url': 'https://www.faceit.com/en/players/PH4M1',
  'region': 'EU',
  'faceitLevel': 10,
  'faceitElo': 2110,
  'matches': [
    {
      'id': 'f-1',
      'finishedAt': DateTime(2026, 11, 29, 20).millisecondsSinceEpoch,
      'kind': 'faceit',
      'map': 'Mirage',
      'outcome': 'win',
      'score': [13, 3],
      'kills': 20,
      'deaths': 10,
      'assists': 5,
    },
  ],
};

final _board = {
  'source': 'leetify',
  'map': 'Ancient',
  'statLabel': 'DPR',
  'teams': [
    {'id': 'Team 2', 'won': true, 'roundsWon': 13},
    {'id': 'Team 3', 'won': false, 'roundsWon': 9},
  ],
  'players': [
    {
      'id': _steam,
      'name': 'Phami',
      'team': 'Team 2',
      'kills': 24,
      'deaths': 15,
      'assists': 4,
      'stat': 96,
    },
    {
      'id': '76561198000000001',
      'name': 'Rival',
      'team': 'Team 3',
      'kills': 18,
      'deaths': 20,
      'assists': 2,
      'stat': 80,
    },
  ],
};

Future<AppState> _state(List<Uri> asked) async {
  SharedPreferences.setMockInitialValues({});
  return AppState(
    api: TrackerApi(
      const TrackerConfig(baseUrl: 'https://t.test', appKey: 'k'),
      client: MockClient((r) async {
        asked.add(r.url);
        if (r.url.path == '/v1/cs2/player') {
          final q = r.url.queryParameters['q'];
          if (q == 'nobody')
            return http.Response(
              '{"error":"Couldn\'t find that player on Leetify or FACEIT. Check the link or nickname."}',
              404,
            );
          if (q == 'faceitonly')
            return http.Response(
              jsonEncode({'premier': null, 'faceit': _faceit}),
              200,
            );
          return http.Response(
            jsonEncode({'premier': _leetify, 'faceit': _faceit}),
            200,
          );
        }
        if (r.url.path == '/v1/cs2/leetify')
          return http.Response(jsonEncode(_leetify), 200);
        if (r.url.path == '/v1/cs2/leetify/matches/m-2')
          return http.Response(jsonEncode(_board), 200);
        if (r.url.path == '/v1/cs2/faceit')
          return http.Response(
            '{"error":"FACEIT has no data for that player."}',
            404,
          );
        return http.Response('{}', 200);
      }),
    ),
    prefs: await SharedPreferences.getInstance(),
  );
}

void main() {
  test('CS Rating and FACEIT colours, skill groups', () {
    expect(premierColor(4999), const Color(0xFFB0C3D9));
    expect(premierColor(15230), const Color(0xFF8847FF));
    expect(premierColor(31000), const Color(0xFFFFD700));
    expect(faceitLevelColor(10), const Color(0xFFFE1F00));
    expect(skillGroup(18), 'The Global Elite');
    expect(skillGroup(0), isNull);
  });

  testWidgets(
    'one search: a Steam link shows Premier and FACEIT on one page, with a toggle',
    (tester) async {
      final asked = <Uri>[];
      final state = await _state(asked);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: const MaterialApp(
            home: SearchPage(initialGame: Game.apex, initialCs2: true),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.text('Steam link, Steam ID or FACEIT nickname'),
        findsOneWidget,
      ); // one field, no source switch
      expect(find.byType(LeetifyAttribution), findsOneWidget);
      await tester.enterText(
        find.byType(TextField),
        'https://steamcommunity.com/profiles/$_steam',
      );
      await tester.ensureVisible(find.byType(Cs2Button));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Cs2Button));
      await tester.pumpAndSettle();

      expect(asked.last.path, '/v1/cs2/player');
      expect(
        asked.last.queryParameters['q'],
        'https://steamcommunity.com/profiles/$_steam',
      );
      expect(find.byType(SegmentToggle<Cs2Source>), findsOneWidget);
      expect(find.text('CS RATING · PREMIER'), findsOneWidget);
      expect(
        find.text('15,230'),
        findsWidgets,
      ); // CS Rating (and the match's rating after)
      expect(find.text('TODAY'), findsOneWidget);
      expect(find.textContaining('WINGMAN MASTER GUARDIAN II'), findsOneWidget);
      // Not Leetify's copy of the FACEIT level, nor per-map Competitive ranks.
      expect(find.textContaining('Level 7'), findsNothing);
      expect(find.text('Competitive'), findsNothing);

      // Premier first: ratings and Premier matches.
      await tester.scrollUntilVisible(
        find.text('78'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('78'), findsOneWidget); // Aim, as Leetify shows it
      await tester.scrollUntilVisible(
        find.text('13 – 9'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('13 – 9'), findsOneWidget);
      expect(find.text('13 – 3'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('View on Leetify'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byType(LeetifyAttribution), findsWidgets);

      // A match: both teams, the player's own first.
      final row = find.descendant(
        of: find.byType(Cs2MatchList),
        matching: find.text('ANCIENT'),
      );
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(find.text('Your Team'), findsOneWidget);
      expect(find.text('24 / 15 / 4'), findsOneWidget);
      expect(find.text('DPR'), findsWidgets);
      await tester.pageBack();
      await tester.pumpAndSettle();

      // FACEIT: its rank card and matches instead, and no Leetify ratings.
      await tester.ensureVisible(find.byType(SegmentToggle<Cs2Source>));
      await tester.pumpAndSettle();
      await tester.tap(
        find
            .descendant(
              of: find.byType(SegmentToggle<Cs2Source>),
              matching: find.text('FACEIT'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.text('FACEIT ELO'), findsOneWidget);
      expect(find.text('2,110'), findsOneWidget);
      expect(find.text('Level 10'), findsOneWidget);
      expect(find.text('Ratings'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('13 – 3'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('13 – 9'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('View on FACEIT'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('View on FACEIT'), findsOneWidget);
    },
  );

  testWidgets(
    'one search: a FACEIT-only player, and a friendly error when not found',
    (tester) async {
      final asked = <Uri>[];
      final state = await _state(asked);
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: const MaterialApp(
            home: SearchPage(initialGame: Game.apex, initialCs2: true),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), 'nobody');
      await tester.ensureVisible(find.byType(Cs2Button));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Cs2Button));
      await tester.pumpAndSettle();
      expect(
        find.text(
          "Couldn't find that player on Leetify or FACEIT. Check the link or nickname.",
        ),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), 'faceitonly');
      await tester.tap(find.byType(Cs2Button));
      await tester.pumpAndSettle();
      // Opens on FACEIT, the side they have; both tabs are still there.
      expect(find.text('FACEIT ELO'), findsOneWidget);
      expect(find.byType(SegmentToggle<Cs2Source>), findsOneWidget);
      expect(
        find.byType(LeetifyAttribution),
        findsNothing,
      ); // nothing from Leetify on the page
      // The Premier tab says why it's empty.
      await tester.tap(
        find
            .descendant(
              of: find.byType(SegmentToggle<Cs2Source>),
              matching: find.text('PREMIER'),
            )
            .first,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('No Premier data for PH4M1'), findsOneWidget);
    },
  );

  testWidgets('the home CS2 tab: link with a Steam link, then the dashboard', (
    tester,
  ) async {
    final asked = <Uri>[];
    final state = await _state(asked);
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await tester.pump();
    await tester.tap(find.byTooltip('CS2'));
    await tester.pumpAndSettle();
    expect(find.text('SEE YOUR CS2 RANK'), findsOneWidget);
    await tester.tap(find.text('LINK CS2 ACCOUNT'));
    await tester.pumpAndSettle();
    expect(find.text('Link CS2'), findsOneWidget); // the link page
    await tester.enterText(find.byType(TextField), _steam);
    await tester.tap(find.text('LINK'));
    await tester.pumpAndSettle();

    // Only the link is saved; the profile is in memory.
    expect(state.cs2Link!.query, _steam);
    expect(state.cs2Tab, isTrue);
    expect(find.text('CS RATING · PREMIER'), findsOneWidget);
    expect(find.text('15,230'), findsWidgets);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('Ratings'), findsOneWidget);
    expect(
      find.text('PREMIER'),
      findsWidgets,
    ); // the source, no longer "Leetify"
    await tester.scrollUntilVisible(
      find.text('View on Leetify'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    // At the bottom, and in the (shareable) session card.
    expect(find.byType(LeetifyAttribution), findsWidgets);

    // Switch to FACEIT: its rank card, remembered.
    await tester.ensureVisible(find.byType(SegmentToggle<Cs2Source>));
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(
            of: find.byType(SegmentToggle<Cs2Source>),
            matching: find.text('FACEIT'),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(state.cs2View, Cs2Source.faceit);
    expect(
      (await SharedPreferences.getInstance()).getString('cs2.view'),
      'faceit',
    );
    await tester.scrollUntilVisible(
      find.text('FACEIT ELO'),
      -200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('FACEIT ELO'), findsOneWidget);
    expect(find.text('Ratings'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  test('CS2 today: games, W/L and the rating change since before today', () {
    final now = DateTime(2026, 12, 1, 22);
    Map<String, Object?> m(String id, DateTime at, String outcome, int rank) =>
        {
          'id': id,
          'finishedAt': at.millisecondsSinceEpoch,
          'kind': 'premier',
          'map': 'Mirage',
          'outcome': outcome,
          'rank': rank,
        };
    final p = Cs2Profile.fromJson({
      'source': 'leetify',
      'name': 'Phami',
      'url': 'u',
      'premier': 15400,
      'matches': [
        m('c', DateTime(2026, 12, 1, 21), 'win', 15400),
        m('b', DateTime(2026, 12, 1, 20), 'loss', 15180),
        m('a', DateTime(2026, 11, 30, 21), 'win', 15230),
      ],
    });
    final today = cs2Today(p, now: now);
    expect(
      [today.games, today.wins, today.losses, today.delta],
      [2, 1, 1, 170],
    );
    expect(Cs2MapStat.from(p.matches).single.games, 3);
  });

  test('CS2 head to head rows', () {
    final me = Cs2Profile.fromJson({..._leetify});
    final them = Cs2Profile.fromJson({
      ..._leetify,
      'name': 'Rival',
      'premier': 16000,
      'ratings': {'aim': 50},
    });
    final rows = {for (final r in cs2CompareRows(me, them)) r.label: r};
    expect(rows['CS Rating']!.winner, -1);
    expect(rows['Aim']!.winner, 1);
  });

  test('only the CS2 link is saved, not Leetify data', () async {
    final asked = <Uri>[];
    final state = await _state(asked);
    await state.linkCs2(_steam);
    final prefs = await SharedPreferences.getInstance();
    expect(jsonDecode(prefs.getString('cs2.link')!), {
      'source': 'leetify',
      'query': _steam,
      'name': 'Phami',
    });
    expect(prefs.getKeys().where((k) => k.startsWith('cs2')), {'cs2.link'});
    await state.unlinkCs2();
    expect(prefs.getString('cs2.link'), isNull);
  });

  test('CS2 sessions counted from the recent matches: 90-minute gaps, rating change per match', () {
    final t = DateTime(2026, 12, 1, 20);
    Map<String, Object?> m(
      String id,
      int minutes,
      String outcome,
      int? rank, {
      String kind = 'premier',
    }) => {
      'id': id,
      'finishedAt': t.add(Duration(minutes: minutes)).millisecondsSinceEpoch,
      'kind': kind,
      'map': 'Mirage',
      'outcome': outcome,
      'rank': rank,
    };
    // Newest first, as Leetify sends them: tonight's three matches 45-50 min apart, and yesterday.
    final matches = [
      for (final j in [
        m('d', 95, 'win', 15400),
        m('c', 50, 'win', 15290),
        m('b', 0, 'loss', 15180),
        m('a', -24 * 60, 'win', 15230),
      ])
        Cs2Match.fromJson(j),
    ];
    final sessions = cs2Sessions(matches, kind: 'premier');
    expect(sessions.length, 2);
    final tonight = sessions.first;
    expect(tonight.matches.map((x) => x.id), ['b', 'c', 'd']);
    expect(tonight.deltas, [-50, 110, 110]); // b against yesterday's 15,230
    expect(
      [tonight.net, tonight.best, tonight.worst, tonight.wins, tonight.losses],
      [170, 110, -50, 2, 1],
    );
    expect([tonight.startRating, tonight.endRating], [15230, 15400]);
    expect(tonight.isOver(t.add(const Duration(minutes: 150))), isFalse);
    expect(tonight.isOver(t.add(const Duration(minutes: 200))), isTrue);
    // The oldest match has nothing before it to compare with.
    expect(sessions.last.deltas, [null]);
    expect(sessions.last.net, isNull);
  });

  testWidgets('CS2 session card: rating change, Premier range, games and W/L', (
    tester,
  ) async {
    final t = DateTime(2026, 12, 1, 22);
    final p = Cs2Profile.fromJson({
      ..._leetify,
      'matches': [
        {
          'id': 'c',
          'finishedAt': t
              .subtract(const Duration(minutes: 10))
              .millisecondsSinceEpoch,
          'kind': 'premier',
          'map': 'Ancient',
          'outcome': 'win',
          'rank': 15400,
        },
        {
          'id': 'b',
          'finishedAt': t
              .subtract(const Duration(minutes: 60))
              .millisecondsSinceEpoch,
          'kind': 'premier',
          'map': 'Nuke',
          'outcome': 'loss',
          'rank': 15180,
        },
        {
          'id': 'a',
          'finishedAt': t
              .subtract(const Duration(days: 1))
              .millisecondsSinceEpoch,
          'kind': 'premier',
          'map': 'Nuke',
          'outcome': 'win',
          'rank': 15230,
        },
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [Cs2SessionsCard(profile: p, player: 'Phami', now: t)],
          ),
        ),
      ),
    );
    expect(find.text('CURRENT SESSION'), findsOneWidget);
    expect(find.text('+170'), findsOneWidget);
    expect(find.text('15,230 → 15,400'), findsOneWidget);
    expect(find.text('1 / 2'), findsOneWidget);
    expect(find.byType(LeetifyAttribution), findsOneWidget);
  });

  test(
    'Premier profiles keep only Premier matches, whatever the response holds',
    () {
      final p = Cs2Profile.fromJson({
        ..._leetify,
        'matches': [
          {
            'id': 'p',
            'finishedAt': 1,
            'kind': 'premier',
            'outcome': 'win',
            'rank': 15230,
          },
          {'id': 'f', 'finishedAt': 2, 'kind': 'faceit', 'outcome': 'loss'},
          {'id': 'c', 'finishedAt': 3, 'kind': 'competitive', 'outcome': 'win'},
        ],
      });
      expect(p.matches.map((m) => m.id), ['p']);
      expect(Cs2Source.leetify.label, 'Premier');
      final faceit = Cs2Profile.fromJson({
        'source': 'faceit',
        'name': 'x',
        'url': 'u',
        'matches': [
          {'id': 'f', 'kind': 'faceit'},
        ],
      });
      expect(faceit.matches.length, 1);
    },
  );

  test(
    'CS2 head to head: Premier compares Premier things, FACEIT compares FACEIT',
    () {
      final me = Cs2Profile.fromJson({..._leetify});
      final them = Cs2Profile.fromJson({
        ..._leetify,
        'name': 'Rival',
        'premier': 16000,
      });
      final premierRows = cs2CompareRows(me, them).map((r) => r.label);
      expect(premierRows, containsAll(['CS Rating', 'Wingman', 'Aim']));
      expect(premierRows.where((l) => l.contains('FACEIT')), isEmpty);
      final f1 = Cs2Profile.fromJson({
        'source': 'faceit',
        'name': 'a',
        'url': 'u',
        'faceitElo': 1500,
        'faceitLevel': 7,
      });
      final f2 = Cs2Profile.fromJson({
        'source': 'faceit',
        'name': 'b',
        'url': 'u',
        'faceitElo': 1700,
        'faceitLevel': 8,
      });
      expect(
        cs2CompareRows(f1, f2).map((r) => r.label),
        containsAll(['FACEIT Elo', 'FACEIT level']),
      );
      expect(
        cs2CompareRows(f1, f2).map((r) => r.label),
        isNot(contains('CS Rating')),
      );
    },
  );
}
