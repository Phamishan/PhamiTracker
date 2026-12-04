import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:http/http.dart' as http;

import '../models/account.dart';
import '../models/game.dart';
import '../models/leaderboard.dart';
import '../models/match_detail.dart';
import '../models/player_query.dart';
import '../models/cs2.dart';
import '../models/premier.dart';
import '../models/summary.dart';

class TrackerApiException implements Exception {
  TrackerApiException(this.message, [this.statusCode]);

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Where the worker lives. Comes from `.env` (written by Codemagic from the phamitracker_env group).
class TrackerConfig {
  const TrackerConfig({required this.baseUrl, required this.appKey});

  final String baseUrl;
  final String appKey;

  bool get isConfigured => baseUrl.isNotEmpty;

  factory TrackerConfig.fromEnv() {
    String read(String key) => dotenv.isInitialized ? (dotenv.maybeGet(key) ?? '') : '';
    return TrackerConfig(
      baseUrl: read('TRACKER_API_URL').replaceAll(RegExp(r'/+$'), ''),
      appKey: read('TRACKER_APP_KEY'),
    );
  }
}

/// Talks to PhamiTracker-Worker, which does the polling of the game APIs.
class TrackerApi {
  TrackerApi(this.config, {http.Client? client}) : _client = client ?? http.Client();

  final TrackerConfig config;
  final http.Client _client;

  static int get _tzOffset => DateTime.now().timeZoneOffset.inMinutes;

  Future<Map<String, dynamic>> _send(String method, String path, {Map<String, String>? query, Object? body}) async {
    if (!config.isConfigured) throw TrackerApiException('TRACKER_API_URL is not set in .env');
    final uri = Uri.parse('${config.baseUrl}$path').replace(queryParameters: query);
    final request = http.Request(method, uri)
      ..headers['x-app-key'] = config.appKey
      ..headers['content-type'] = 'application/json';
    if (body != null) request.body = jsonEncode(body);

    final http.Response res;
    try {
      res = await http.Response.fromStream(await _client.send(request).timeout(const Duration(seconds: 25)));
    } catch (_) {
      throw TrackerApiException("Couldn't reach the tracker. Check your connection.");
    }
    final decoded = res.body.isEmpty ? null : jsonDecode(res.body);
    if (res.statusCode >= 400) {
      final message = decoded is Map ? decoded['error'] as String? : null;
      throw TrackerApiException(message ?? 'Tracker returned ${res.statusCode}', res.statusCode);
    }
    return decoded as Map<String, dynamic>;
  }

  Future<TrackedAccount> link({
    required Game game,
    required String name,
    String? tag,
    required String platform,
    String? region,
  }) async {
    final json = await _send('POST', '/v1/players', body: {
      'game': game.id,
      'name': name,
      'tag': ?tag,
      'platform': platform,
      'region': ?region,
    });
    final player = json['player'] as Map<String, dynamic>;
    return TrackedAccount(
      playerId: player['id'] as String,
      game: game,
      name: player['name'] as String? ?? name,
      tag: player['tag'] as String?,
      platform: platform,
      region: region,
    );
  }

  Future<PlayerSummary> summary(String playerId, {bool refresh = false, int days = 14}) async {
    final json = await _send('GET', '/v1/players/$playerId', query: {
      'tzOffset': '$_tzOffset',
      'days': '$days',
      if (refresh) 'refresh': '1',
    });
    return PlayerSummary.fromJson(json);
  }

  /// Daily scores for the climb chart. `days: 0` = since the account was linked.
  Future<List<DayPoint>> history(String playerId, int days) async {
    final json = await _send('GET', '/v1/players/$playerId/history', query: {'days': '$days', 'tzOffset': '$_tzOffset'});
    return [for (final d in (json['history'] as List? ?? const [])) DayPoint.fromJson(d as Map<String, dynamic>)];
  }

  /// By Legend/Agent and By Map over every recorded game.
  Future<Breakdown> breakdown(String playerId) async =>
      Breakdown.fromJson(await _send('GET', '/v1/players/$playerId/breakdown'));

  /// Every game on one legend/agent ([byMap] false) or map, newest first.
  Future<List<MatchEntry>> gamesOn(String playerId, {required String name, required bool byMap, required StatsRange range}) async {
    final json = await _send('GET', '/v1/players/$playerId/games', query: {
      'by': byMap ? 'map' : 'character',
      'name': name,
      'range': range.name,
    });
    return [for (final m in (json['matches'] as List? ?? const [])) MatchEntry.fromJson(m as Map<String, dynamic>)];
  }

  /// You ([me]) and your favourites in [game], ranked by points this week or this split/act.
  Future<List<LeaderboardRow>> leaderboard(Game game, {required String range, String? me, required List<PlayerQuery> players}) async {
    final json = await _send('POST', '/v1/leaderboard', body: {
      'game': game.id,
      'range': range,
      'me': ?me,
      'players': [for (final q in players) q.toJson()],
    });
    return [for (final r in (json['rows'] as List? ?? const [])) LeaderboardRow.fromJson(game, r as Map<String, dynamic>)];
  }

  /// A CS2 player from Leetify (Steam link / ID) or FACEIT (nickname), looked up live.
  Future<Cs2Profile> cs2Profile(Cs2Source source, String query) async =>
      Cs2Profile.fromJson(await _send('GET', '/v1/cs2/${source.id}', query: {'q': query}));

  /// A CS2 match's scoreboard.
  Future<Cs2Scoreboard> cs2Match(Cs2Source source, String matchId) async =>
      Cs2Scoreboard.fromJson(await _send('GET', '/v1/cs2/${source.id}/matches/$matchId'));

  /// A VALORANT Premier team ("PlaceHoldia", "PLH").
  Future<PremierTeam> premierTeam({required String name, required String tag}) async =>
      PremierTeam.fromJson(await _send('GET', '/v1/premier', query: {'name': name, 'tag': tag}));

  /// Anyone's player page, looked up live without tracking them.
  Future<PlayerSummary> search({
    required Game game,
    required String name,
    String? tag,
    required String platform,
    String? region,
  }) async {
    final json = await _send('GET', '/v1/search', query: {
      'game': game.id,
      'name': name,
      'tag': ?tag,
      'platform': platform,
      'region': ?region,
      'tzOffset': '$_tzOffset',
    });
    return PlayerSummary.fromJson(json);
  }

  /// Full scoreboard for one VALORANT match.
  Future<MatchDetail> valorantMatch(String matchId, {required String region}) async =>
      MatchDetail.fromJson(await _send('GET', '/v1/valorant/matches/$matchId', query: {'region': region}));

  /// A match's scoreboard for either Riot game ([region]: VALORANT region or LOL server).
  Future<MatchDetail> matchDetail(Game game, String matchId, {required String region}) async => game == Game.lol
      ? MatchDetail.fromJson(await _send('GET', '/v1/lol/matches/$matchId', query: {'server': region}))
      : valorantMatch(matchId, region: region);

  /// Lets the worker push each new game to a running Live Activity.
  Future<void> registerLiveActivity(String playerId, {required String token, required bool sandbox, int? startScore}) =>
      _send('POST', '/v1/players/$playerId/live-activity', body: {
        'token': token,
        'sandbox': sandbox,
        'startScore': ?startScore,
      });

  Future<void> endLiveActivity(String playerId, String token) =>
      _send('DELETE', '/v1/players/$playerId/live-activity/$token');

  /// Notifications about these favourites, and about reaching these goals, go to this phone
  /// (replaces its previous lists). [goals] are {playerId, label, targetScore}.
  Future<List<PlayerQuery>> registerNotifications(
    String token, {
    required bool sandbox,
    required List<PlayerQuery> follows,
    List<Map<String, Object>> goals = const [],
    List<Map<String, Object>> accounts = const [],
  }) async {
    final json = await _send('POST', '/v1/notifications', body: {
        'token': token,
        'sandbox': sandbox,
        'follows': [for (final q in follows) q.toJson()],
        'goals': goals,
        // Your own linked accounts: for "your Wrapped is ready" in a split's last week.
        'accounts': accounts,
    });
    // Favourites the worker couldn't look up (renamed, wrong platform, ...).
    return [
      for (final m in (json['missing'] as List? ?? const []))
        if (m is Map<String, dynamic>)
          try_(() => PlayerQuery.fromJson(m)),
    ].nonNulls.toList();
  }

  Future<void> unregisterNotifications(String token) => _send('DELETE', '/v1/notifications/$token');

  Future<void> unlink(String playerId) => _send('DELETE', '/v1/players/$playerId');

  Future<MapRotation> apexMaps() async => MapRotation.fromJson(await _send('GET', '/v1/apex/maps'));
}

/// [f]'s result, or null if it throws (for parsing lists where one bad item shouldn't fail all).
T? try_<T>(T Function() f) {
  try {
    return f();
  } catch (_) {
    return null;
  }
}
