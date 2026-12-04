import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phamitracker/models/player_query.dart';
import 'package:phamitracker/models/game.dart';
import 'package:phamitracker/models/leaderboard.dart';
import 'package:phamitracker/pages/leaderboard_page.dart';
import 'package:phamitracker/services/app_state.dart';
import 'package:phamitracker/services/notification_service.dart';
import 'package:phamitracker/services/tracker_api.dart';
import 'package:phamitracker/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Notifications extends NotificationService {
  @override
  Future<String?> requestToken() async => 'ab' * 32;

  @override
  void listen(ValueChanged<NotificationTarget> onOpen) {}
}

const _meeji = PlayerQuery(game: Game.apex, name: 'meeji', platform: 'PC');

void main() {
  testWidgets(
    'favourites sync: retried after a failure, and missing favourites reported',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'search.favorites': jsonEncode([
          _meeji.toJson(),
          const PlayerQuery(
            game: Game.apex,
            name: 'Nobody',
            platform: 'PC',
          ).toJson(),
        ]),
      });
      var calls = 0;
      final state = AppState(
        api: TrackerApi(
          const TrackerConfig(baseUrl: 'https://t.test', appKey: 'k'),
          client: MockClient((r) async {
            if (r.url.path != '/v1/notifications')
              return http.Response('{}', 200);
            calls++;
            // The worker is down the first time.
            if (calls == 1) return http.Response('{"error":"down"}', 503);
            return http.Response(
              jsonEncode({
                'ok': true,
                'missing': [
                  {'game': 'apex', 'name': 'Nobody', 'platform': 'PC'},
                ],
              }),
              200,
            );
          }),
        ),
        prefs: await SharedPreferences.getInstance(),
        notifications: _Notifications(),
      );
      await state.setNotificationsEnabled(true);
      await tester.pump();
      expect(calls, 1);
      expect(state.missingFavorites, isEmpty);
      // 30 seconds later it tries again.
      await tester.pump(const Duration(seconds: 31));
      await tester.pump();
      expect(calls, 2);
      expect(state.missingFavorites.map((q) => q.name), ['Nobody']);
    },
  );

  testWidgets(
    'leaderboard: you and your favourites by points, this week and this split',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'account.apex': jsonEncode({
          'playerId': 'me',
          'game': 'apex',
          'name': 'PHAMI',
          'platform': 'PC',
        }),
        'search.favorites': jsonEncode([_meeji.toJson()]),
      });
      final bodies = <Map<String, dynamic>>[];
      final state = AppState(
        api: TrackerApi(
          const TrackerConfig(baseUrl: 'https://t.test', appKey: 'k'),
          client: MockClient((r) async {
            if (r.url.path != '/v1/leaderboard')
              return http.Response('{}', 200);
            final body = jsonDecode(r.body) as Map<String, dynamic>;
            bodies.add(body);
            final week = body['range'] == 'week';
            return http.Response(
              jsonEncode({
                'rows': [
                  {
                    'name': 'meeji',
                    'platform': 'PC',
                    'rank': 'Platinum IV',
                    'delta': week ? 250 : 900,
                    'games': 2,
                    'wins': 2,
                    'losses': 0,
                  },
                  {
                    'me': true,
                    'name': 'PHAMI',
                    'platform': 'PC',
                    'rank': 'Platinum I',
                    'delta': week ? 150 : 1200,
                    'games': 3,
                    'wins': 2,
                    'losses': 1,
                  },
                ],
              }),
              200,
            );
          }),
        ),
        prefs: await SharedPreferences.getInstance(),
      );
      await tester.pumpWidget(
        AppScope(
          state: state,
          child: const MaterialApp(
            home: LeaderboardPage(initialGame: Game.apex),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(bodies.single['me'], 'me');
      expect(bodies.single['players'], [_meeji.toJson()]);
      expect(find.text('+250 RP'), findsOneWidget);
      expect(find.text('YOU'), findsOneWidget);
      expect(find.text('This week'.toUpperCase()), findsOneWidget);

      await tester.tap(find.text('THIS SPLIT'));
      await tester.pumpAndSettle();
      expect(bodies.last['range'], 'split');
      expect(find.text('+1,200 RP'), findsOneWidget);
    },
  );

  test('a leaderboard row opens the account it was tracked by, shown by its display name', () {
    final row = LeaderboardRow.fromJson(Game.apex, {
      'name': 'meeji',
      'platform': 'PC',
      'lookup': {'name': 'm4jg44rd', 'tag': null},
    });
    expect(row.label, 'meeji');
    expect(
      row.query.name,
      'm4jg44rd',
    ); // searching "meeji" would find someone else
    expect(row.query.label, 'meeji');
    final old = LeaderboardRow.fromJson(Game.valorant, {
      'name': 'Pray',
      'tag': '1551',
      'platform': 'pc',
      'region': 'eu',
    });
    expect([old.query.name, old.query.tag], ['Pray', '1551']);
  });
}
