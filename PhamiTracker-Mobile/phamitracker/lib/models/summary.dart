import 'game.dart';
import 'insights.dart';

int? _int(Object? v) => v is num ? v.toInt() : null;
DateTime? _time(Object? v) =>
    v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

/// What the worker knows about a player: rank, today's numbers, history and recent matches.
class PlayerSummary {
  PlayerSummary({
    required this.game,
    required this.name,
    required this.score,
    required this.rankLabel,
    required this.rank,
    required this.status,
    required this.today,
    required this.history,
    required this.maps,
    required this.matches,
    required this.polledAt,
    required this.serverTime,
    this.level,
    this.error,
    this.season,
    this.tracked = true,
    this.trackedId,
    this.characters = const [],
    this.predator,
    this.split,
    this.previousSplit,
  });

  final Game game;
  final String name;
  final int? score;
  final String? rankLabel;
  final RankInfo rank;
  final PlayerStatus status;
  final TodayStats today;
  final List<DayPoint> history;
  final List<MapStat> maps;
  final List<MatchEntry> matches;
  final DateTime? polledAt;
  final DateTime serverTime;
  final int? level;
  final String? error;

  /// Apex only: current season and ranked split dates.
  final SeasonInfo? season;

  /// Search results: whether anyone tracks this account (so its matches were recorded).
  final bool tracked;

  /// Search results for a tracked account: its id, for loading every game (breakdown, games).
  final String? trackedId;

  /// RP/RR per legend (Apex) or agent (VALORANT) this split/act.
  final List<MapStat> characters;

  /// Apex only: the Predator cutoff on the player's platform.
  final PredatorInfo? predator;

  /// This split/act so far (recap + records), and the last one for a while after a reset.
  final PeriodStats? split;
  final PeriodStats? previousSplit;

  /// Average points per day over the charted history ("~116 RP/day"), or null without enough data.
  int? get pacePerDay {
    final scores = [for (final d in history) ?d.score];
    if (scores.length < 2) return null;
    return ((scores.last - scores.first) / (scores.length - 1)).round();
  }

  factory PlayerSummary.fromJson(Map<String, dynamic> json) {
    final player = json['player'] as Map<String, dynamic>? ?? const {};
    final game = Game.fromId(player['game'] as String?);
    final tag = player['tag'] as String?;
    return PlayerSummary(
      game: game,
      name: tag == null || tag.isEmpty
          ? '${player['name']}'
          : '${player['name']}#$tag',
      score: _int(json['score']),
      rankLabel: json['rankLabel'] as String?,
      rank: RankInfo.fromJson(
        json['rank'] as Map<String, dynamic>? ?? const {},
      ),
      status: PlayerStatus.fromJson(
        json['status'] as Map<String, dynamic>? ?? const {},
      ),
      today: TodayStats.fromJson(
        json['today'] as Map<String, dynamic>? ?? const {},
      ),
      history: [
        for (final d in (json['history'] as List? ?? const []))
          DayPoint.fromJson(d as Map<String, dynamic>),
      ],
      maps: [
        for (final m in (json['maps'] as List? ?? const []))
          MapStat.fromJson(m as Map<String, dynamic>),
      ],
      matches: [
        for (final m in (json['matches'] as List? ?? const []))
          MatchEntry.fromJson(m as Map<String, dynamic>),
      ],
      polledAt: _time(json['polledAt']),
      serverTime: _time(json['serverTime']) ?? DateTime.now(),
      level: _int(json['level']),
      error: json['error'] as String?,
      season: SeasonInfo.tryParse(json['season']),
      tracked: json['tracked'] != false,
      trackedId: json['trackedId'] as String?,
      characters: [
        for (final c in (json['characters'] as List? ?? const []))
          MapStat.fromJson(c as Map<String, dynamic>),
      ],
      predator: PredatorInfo.tryParse(json['predator']),
      split: PeriodStats.tryParse(json['split']),
      previousSplit: PeriodStats.tryParse(json['previousSplit']),
    );
  }
}

class RankInfo {
  const RankInfo({
    this.name,
    this.image,
    this.rr,
    this.ladderPos,
    this.peak,
    this.gamesNeeded = 0,
  });

  final String? name;
  final String? image;

  /// VALORANT RR inside the current division.
  final int? rr;
  final int? ladderPos;
  final String? peak;
  final int gamesNeeded;

  factory RankInfo.fromJson(Map<String, dynamic> json) => RankInfo(
    name: json['name'] as String?,
    image: json['image'] as String? ?? valorantTierIcon(_int(json['tier'])),
    rr: _int(json['rr']),
    ladderPos: _int(json['ladderPos']),
    peak: json['peak'] as String?,
    gamesNeeded: _int(json['gamesNeeded']) ?? 0,
  );
}

class PlayerStatus {
  const PlayerStatus({
    this.online = false,
    this.inGame = false,
    this.text,
    this.legend,
  });

  final bool online;
  final bool inGame;
  final String? text;
  final String? legend;

  factory PlayerStatus.fromJson(Map<String, dynamic> json) => PlayerStatus(
    online: json['online'] == true,
    inGame: json['inGame'] == true,
    text: json['text'] as String?,
    legend: json['legend'] as String?,
  );
}

class TodayStats {
  const TodayStats({
    this.delta = 0,
    this.matches = 0,
    this.wins = 0,
    this.losses = 0,
    this.best,
    this.worst,
    this.series = const [],
  });

  final int delta;
  final int matches;
  final int wins;
  final int losses;
  final int? best;
  final int? worst;

  /// Running total after each of today's games, oldest first.
  final List<int> series;

  factory TodayStats.fromJson(Map<String, dynamic> json) => TodayStats(
    delta: _int(json['delta']) ?? 0,
    matches: _int(json['matches']) ?? 0,
    wins: _int(json['wins']) ?? 0,
    losses: _int(json['losses']) ?? 0,
    best: _int(json['best']),
    worst: _int(json['worst']),
    series: [
      for (final v in (json['series'] as List? ?? const [])) (v as num).toInt(),
    ],
  );
}

class DayPoint {
  const DayPoint({
    required this.day,
    required this.score,
    required this.delta,
    required this.matches,
  });

  final DateTime day;
  final int? score;
  final int delta;
  final int matches;

  factory DayPoint.fromJson(Map<String, dynamic> json) => DayPoint(
    day: DateTime.parse(json['day'] as String),
    score: _int(json['score']),
    delta: _int(json['delta']) ?? 0,
    matches: _int(json['matches']) ?? 0,
  );
}

class MapStat {
  const MapStat({
    required this.map,
    required this.matches,
    required this.delta,
    required this.wins,
    this.kills,
    this.deaths,
  });

  final String map;
  final int matches;
  final int delta;
  final int wins;

  /// VALORANT: kills and deaths over the games that recorded them.
  final int? kills;
  final int? deaths;

  double? get kd => kills == null || deaths == null
      ? null
      : kills! / (deaths! == 0 ? 1 : deaths!);

  factory MapStat.fromJson(Map<String, dynamic> json) => MapStat(
    // Maps send `map`; legends/agents send `name`.
    map: (json['map'] ?? json['name']) as String,
    matches: _int(json['matches']) ?? 0,
    delta: _int(json['delta']) ?? 0,
    wins: _int(json['wins']) ?? 0,
    kills: _int(json['kills']),
    deaths: _int(json['deaths']),
  );
}

class MatchEntry {
  const MatchEntry({
    required this.time,
    required this.delta,
    required this.scoreAfter,
    required this.isAdjustment,
    this.matchId,
    this.map,
    this.character,
    this.rank,
    this.kills,
    this.deaths,
    this.assists,
    this.headshots,
    this.bodyshots,
    this.legshots,
    this.combatScore,
    this.won,
    this.roundsWon,
    this.roundsLost,
  });

  final DateTime time;
  final int delta;
  final int scoreAfter;

  /// Season resets / corrections rather than a played game.
  final bool isAdjustment;

  /// VALORANT match id (opens the full scoreboard). Null for Apex.
  final String? matchId;
  final String? map;

  /// Apex legend or VALORANT agent.
  final String? character;
  final String? rank;
  final int? kills;
  final int? deaths;
  final int? assists;

  /// VALORANT shot breakdown and combat score.
  final int? headshots;
  final int? bodyshots;
  final int? legshots;
  final int? combatScore;
  final bool? won;
  final int? roundsWon;
  final int? roundsLost;

  factory MatchEntry.fromJson(Map<String, dynamic> json) => MatchEntry(
    time: _time(json['ts']) ?? DateTime.now(),
    delta: _int(json['delta']) ?? 0,
    scoreAfter: _int(json['scoreAfter']) ?? 0,
    isAdjustment: json['kind'] == 'adjust',
    matchId: json['matchId'] as String?,
    map: json['map'] as String?,
    character: (json['legend'] ?? json['agent'] ?? json['champion']) as String?,
    rank: json['rank'] as String?,
    kills: _int(json['kills']),
    deaths: _int(json['deaths']),
    assists: _int(json['assists']),
    headshots: _int(json['headshots']),
    bodyshots: _int(json['bodyshots']),
    legshots: _int(json['legshots']),
    combatScore: _int(json['score']),
    won: json['won'] as bool?,
    roundsWon: _int(json['roundsWon']),
    roundsLost: _int(json['roundsLost']),
  );
}

/// Kills, K/D and the like over the recent matches that have stats.
class Performance {
  const Performance({
    required this.games,
    this.kd,
    this.kda,
    this.headshotPct,
    this.acs,
  });

  /// How many matches had stats to count.
  final int games;
  final double? kd;
  final double? kda;
  final double? headshotPct;
  final double? acs;

  static Performance? from(List<MatchEntry> matches) {
    final played = [
      for (final m in matches)
        if (!m.isAdjustment) m,
    ];
    final withKills = [
      for (final m in played)
        if (m.kills != null) m,
    ];
    if (withKills.isEmpty) return null;

    int sum(Iterable<MatchEntry> list, int? Function(MatchEntry) pick) =>
        list.fold(0, (total, m) => total + (pick(m) ?? 0));
    double? ratio(num top, num bottom) => bottom > 0 ? top / bottom : null;

    final withDeaths = [
      for (final m in withKills)
        if (m.deaths != null) m,
    ];
    final kills = sum(withDeaths, (m) => m.kills);
    final deaths = sum(withDeaths, (m) => m.deaths);
    final assists = sum(withDeaths, (m) => m.assists);
    final shots = [
      for (final m in played)
        if (m.headshots != null) m,
    ];
    final scored = [
      for (final m in played)
        if (m.combatScore != null && m.roundsWon != null) m,
    ];
    return Performance(
      games: withKills.length,
      kd: withDeaths.isEmpty ? null : ratio(kills, deaths == 0 ? 1 : deaths),
      kda: withDeaths.isEmpty
          ? null
          : ratio(kills + assists, deaths == 0 ? 1 : deaths),
      headshotPct: ratio(
        100 * sum(shots, (m) => m.headshots),
        sum(shots, (m) => m.headshots) +
            sum(shots, (m) => m.bodyshots) +
            sum(shots, (m) => m.legshots),
      ),
      acs: ratio(
        sum(scored, (m) => m.combatScore),
        sum(scored, (m) => (m.roundsWon ?? 0) + (m.roundsLost ?? 0)),
      ),
    );
  }
}

/// Current Apex season and ranked split (from apexseasons.online, via the worker).
class SeasonInfo {
  const SeasonInfo({
    this.name,
    this.split,
    this.splitEnd,
    this.estimated = true,
  });

  final String? name;
  final int? split;
  final DateTime? splitEnd;
  final bool estimated;

  static SeasonInfo? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return SeasonInfo(
      name: json['season'] as String?,
      split: _int(json['split']),
      splitEnd: _time(json['splitEnd']),
      estimated: json['estimated'] != false,
    );
  }

  /// "Split ends in 22d · ~116 RP/day": the daily pace needed to reach [remaining] before the reset.
  String? goalPace(int remaining, String unit, {DateTime? now}) =>
      splitEnd == null ? null : periodPace(splitEnd!, 'Split', remaining, unit, now: now);
}

/// "Split ends in 14d · ~45 RP/day" / "Act ends in 36d · ~5 RR/day": what's left of the split or
/// act, and how much a day reaches the goal by then. Null once it has ended.
String? periodPace(DateTime end, String noun, int remaining, String unit, {DateTime? now}) {
  final left = end.difference(now ?? DateTime.now());
  if (left.isNegative) return null;
  final ends = left.inHours < 24 ? '$noun ends in ${left.inHours}h' : '$noun ends in ${left.inDays}d';
  if (remaining <= 0) return ends;
  final days = left.inHours < 24 ? 1 : left.inDays;
  return '$ends · ~${(remaining / days).ceil()} $unit/day';
}

/// Official VALORANT rank art (valorant-api.com) for a competitive tier id.
String? valorantTierIcon(int? tier) => tier == null || tier <= 0
    ? null
    : 'https://media.valorant-api.com/competitivetiers/03621f52-342b-cf4e-4f86-9350a49c6d04/$tier/largeicon.png';

/// Apex map rotation.
class MapRotation {
  const MapRotation({this.battleRoyale, this.ranked, this.ltm});

  final RotationPair? battleRoyale;
  final RotationPair? ranked;
  final RotationPair? ltm;

  factory MapRotation.fromJson(Map<String, dynamic> json) => MapRotation(
    battleRoyale: RotationPair.tryParse(json['battleRoyale']),
    ranked: RotationPair.tryParse(json['ranked']),
    ltm: RotationPair.tryParse(json['ltm']),
  );
}

class RotationPair {
  const RotationPair({this.current, this.next});

  final RotationSlot? current;
  final RotationSlot? next;

  static RotationPair? tryParse(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    return RotationPair(
      current: RotationSlot.tryParse(json['current']),
      next: RotationSlot.tryParse(json['next']),
    );
  }
}

class RotationSlot {
  const RotationSlot({
    required this.map,
    this.mode,
    this.image,
    this.start,
    this.end,
  });

  final String map;
  final String? mode;
  final String? image;
  final DateTime? start;
  final DateTime? end;

  static RotationSlot? tryParse(Object? json) {
    if (json is! Map<String, dynamic> || json['map'] == null) return null;
    return RotationSlot(
      map: json['map'] as String,
      mode: json['mode'] as String?,
      image: json['image'] as String?,
      start: _time(json['start']),
      end: _time(json['end']),
    );
  }
}

/// Which games By Legend/Agent and By Map add up: this split/act, or every game since linking.
enum StatsRange {
  all,
  split;

  /// "This split" / "This act" / "All".
  String label(Game game) => this == all ? 'All' : 'This ${game.periodNoun}';

  static StatsRange fromName(String? name) => StatsRange.values.firstWhere(
    (r) => r.name == name,
    orElse: () => StatsRange.split,
  );
}

/// By Legend/Agent and By Map over every recorded game (GET /v1/players/:id/breakdown).
class Breakdown {
  const Breakdown({this.maps = const [], this.characters = const []});

  final List<MapStat> maps;
  final List<MapStat> characters;

  factory Breakdown.fromJson(Map<String, dynamic> json) => Breakdown(
    maps: [
      for (final m in (json['maps'] as List? ?? const []))
        MapStat.fromJson(m as Map<String, dynamic>),
    ],
    characters: [
      for (final c in (json['characters'] as List? ?? const []))
        MapStat.fromJson(c as Map<String, dynamic>),
    ],
  );
}

/// Ranges for the climb chart. [days] 0 means everything since the account was linked.
enum ClimbRange {
  allTime('All', 0),
  threeMonths('3M', 90),
  month('1M', 30),
  twoWeeks('14D', 14),
  week('7D', 7);

  const ClimbRange(this.label, this.days);

  final String label;
  final int days;

  static ClimbRange fromName(String? name) => ClimbRange.values.firstWhere(
    (r) => r.name == name,
    orElse: () => ClimbRange.twoWeeks,
  );
}
