import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:phamitracker/models/game.dart';
import 'package:phamitracker/pages/home_page.dart';
import 'package:phamitracker/pages/search_page.dart';
import 'package:phamitracker/pages/wrapped_page.dart';
import 'package:phamitracker/services/app_state.dart';
import 'package:phamitracker/services/notification_service.dart';
import 'package:phamitracker/services/tracker_api.dart';
import 'package:phamitracker/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stands in for iOS: the test "taps" notifications through it.
class _Taps extends NotificationService {
  ValueChanged<NotificationTarget>? onOpen;

  @override
  void listen(ValueChanged<NotificationTarget> onOpen) => this.onOpen = onOpen;

  void tap(Map<String, dynamic> payload) => onOpen!(NotificationTarget.tryParse(payload)!);
}

final _now = DateTime.now();

Map<String, dynamic> _summary(String game, String name) => {
      'player': {'id': '$game-1', 'game': game, 'name': name, 'platform': 'PC'},
      'score': 11374,
      'rankLabel': 'Platinum I',
      'rank': {'name': 'Platinum I'},
      'today': {'delta': 0},
      'matches': [],
      'serverTime': _now.millisecondsSinceEpoch,
      'split': {
        'kind': 'split',
        'name': 'Season 31 · Cipher · Split 1',
        'start': _now.subtract(const Duration(days: 40)).millisecondsSinceEpoch,
        'end': _now.add(const Duration(days: 3)).millisecondsSinceEpoch,
        'games': 141,
        'wins': 80,
        'losses': 61,
        'net': 852,
      },
    };

Future<(AppState, _Taps, List<Uri>)> _app() async {
  SharedPreferences.setMockInitialValues({
    'game': 'valorant',
    'account.apex': jsonEncode({'playerId': 'apex-1', 'game': 'apex', 'name': 'PHAMI', 'platform': 'PC'}),
  });
  final taps = _Taps();
  final asked = <Uri>[];
  final state = AppState(
    api: TrackerApi(
      const TrackerConfig(baseUrl: 'https://t.test', appKey: 'k'),
      client: MockClient((r) async {
        asked.add(r.url);
        if (r.url.path == '/v1/players/apex-1') return http.Response(jsonEncode(_summary('apex', 'PHAMI')), 200);
        if (r.url.path == '/v1/search') {
          return http.Response(jsonEncode({..._summary('apex', 'meeji'), 'player': {'id': null, 'game': 'apex', 'name': 'meeji', 'platform': 'PC'}}), 200);
        }
        return http.Response('{}', 200);
      }),
    ),
    prefs: await SharedPreferences.getInstance(),
    notifications: taps,
  );
  return (state, taps, asked);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  test('reading where a notification leads', () {
    expect(NotificationTarget.tryParse({'open': 'wrapped', 'game': 'lol'})!.game, Game.lol);
    expect(NotificationTarget.tryParse({'open': 'home', 'game': 'apex'})!.kind, 'home');
    final player = NotificationTarget.tryParse({
      'open': 'player',
      'player': {'game': 'valorant', 'name': 'meeji', 'tag': 'real', 'platform': 'pc', 'region': 'eu'},
    })!;
    expect([player.player!.name, player.player!.tag, player.game], ['meeji', 'real', Game.valorant]);
    expect(NotificationTarget.tryParse({'open': 'wrapped'}), isNull); // no game
    expect(NotificationTarget.tryParse({'aps': {}}), isNull);
  });

  testWidgets('tapping "your Wrapped is ready" opens that game and its Wrapped', (tester) async {
    final (state, taps, _) = await _app();
    await tester.pumpWidget(AppScope(state: state, child: const MaterialApp(home: HomePage())));
    await _settle(tester);
    expect(state.game, Game.valorant);

    taps.tap({'open': 'wrapped', 'game': 'apex'});
    await _settle(tester);
    expect(state.game, Game.apex);
    expect(find.byType(WrappedPage), findsOneWidget);
    expect(find.text('Season 31 · Cipher · Split 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("tapping a goal notification opens the game's tab", (tester) async {
    final (state, taps, _) = await _app();
    await tester.pumpWidget(AppScope(state: state, child: const MaterialApp(home: HomePage())));
    await _settle(tester);
    taps.tap({'open': 'home', 'game': 'apex'});
    await _settle(tester);
    expect(state.game, Game.apex);
    expect(find.byType(WrappedPage), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("tapping a favourite's notification opens their profile", (tester) async {
    final (state, taps, asked) = await _app();
    await tester.pumpWidget(AppScope(state: state, child: const MaterialApp(home: HomePage())));
    await _settle(tester);
    taps.tap({
      'open': 'player',
      'player': {'game': 'apex', 'name': 'meeji', 'platform': 'PC'},
    });
    await _settle(tester);
    final search = asked.lastWhere((u) => u.path == '/v1/search').queryParameters;
    expect([search['game'], search['name'], search['platform']], ['apex', 'meeji', 'PC']);
    expect(find.byType(PlayerPage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
