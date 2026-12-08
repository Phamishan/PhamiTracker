import 'package:flutter/painting.dart';

/// Where a CS2 profile comes from. Both are looked up live; nothing is stored (Leetify's rules).
/// "Premier" is the Leetify source (the id stays `leetify`, which saved links use); its data
/// still carries Leetify's badge and "View on Leetify" links.
enum Cs2Source {
  leetify('Premier', 'Steam profile link or Steam ID'),
  faceit('FACEIT', 'FACEIT nickname');

  const Cs2Source(this.label, this.hint);

  final String label;
  final String hint;
  String get id => name;
}

int? _int(Object? v) => v is num ? v.round() : int.tryParse('$v');
double? _double(Object? v) => v is num ? v.toDouble() : double.tryParse('$v');
DateTime? _time(Object? v) => v is num ? DateTime.fromMillisecondsSinceEpoch(v.toInt()) : null;

/// Your own CS2 profile: only what to look up (a Steam link / ID or FACEIT nickname) and the name.
/// Leetify's data itself is never saved (its guidelines); it's fetched fresh each time.
class Cs2Link {
  const Cs2Link({required this.source, required this.query, required this.name});

  /// What the query was found as first (older links looked up one source only).
  final Cs2Source source;

  /// The Steam link / Steam ID or FACEIT nickname that was linked; it finds both sides.
  final String query;
  final String name;

  Map<String, dynamic> toJson() => {'source': source.id, 'query': query, 'name': name};

  factory Cs2Link.fromJson(Map<String, dynamic> json) => Cs2Link(
        source: json['source'] == 'faceit' ? Cs2Source.faceit : Cs2Source.leetify,
        query: json['query'] as String? ?? '',
        name: json['name'] as String? ?? '',
      );
}

/// One CS2 player, both sides (GET /v1/cs2/player): Premier from Leetify and FACEIT, found from
/// either a Steam link or a FACEIT nickname. Either side may be missing, never both.
class Cs2Player {
  const Cs2Player({this.premier, this.faceit}) : assert(premier != null || faceit != null);

  final Cs2Profile? premier;
  final Cs2Profile? faceit;

  /// The side the name and picture come from (Premier when there is one).
  Cs2Profile get main => premier ?? faceit!;
  String get name => main.name;
  String? get avatar => premier?.avatar ?? faceit?.avatar;

  Cs2Profile? of(Cs2Source source) => source == Cs2Source.leetify ? premier : faceit;

  /// The sides there are, Premier first.
  List<Cs2Source> get sources => [if (premier != null) Cs2Source.leetify, if (faceit != null) Cs2Source.faceit];

  /// [wanted] if there's data for it, otherwise the first side there is.
  Cs2Source show(Cs2Source? wanted) => wanted != null && of(wanted) != null ? wanted : sources.first;

  /// Both sides are the same person when the Steam account or a profile id matches.
  bool isSame(Cs2Player other) {
    final steam = main.steam64 ?? faceit?.steam64;
    final otherSteam = other.main.steam64 ?? other.faceit?.steam64;
    if (steam != null && steam == otherSteam) return true;
    return (premier != null && premier!.id == other.premier?.id) || (faceit != null && faceit!.id == other.faceit?.id);
  }

  factory Cs2Player.fromJson(Map<String, dynamic> json) {
    Cs2Profile? side(Object? v, String source) =>
        v is Map<String, dynamic> ? Cs2Profile.fromJson({...v, 'source': source}) : null;
    return Cs2Player(premier: side(json['premier'], 'leetify'), faceit: side(json['faceit'], 'faceit'));
  }
}

/// A CS2 player from one source (one side of a [Cs2Player]).
class Cs2Profile {
  const Cs2Profile({
    required this.source,
    required this.name,
    required this.url,
    this.id,
    this.steam64,
    this.avatar,
    this.country,
    this.region,
    this.premier,
    this.faceitLevel,
    this.faceitElo,
    this.wingman,
    this.winrate,
    this.totalMatches,
    this.aim,
    this.positioning,
    this.utility,
    this.matches = const [],
  });

  final Cs2Source source;
  final String name;

  /// Leetify / FACEIT profile page ("View on Leetify").
  final String url;
  final String? id;
  final String? steam64;
  final String? avatar;
  final String? country;
  final String? region;

  /// CS Rating in Premier.
  final int? premier;
  final int? faceitLevel;
  final int? faceitElo;

  /// Wingman skill group (1-18).
  final int? wingman;

  /// 0-1 (Leetify).
  final double? winrate;
  final int? totalMatches;

  /// Leetify's 0-100 ratings, as Leetify gives them.
  final double? aim;
  final double? positioning;
  final double? utility;

  final List<Cs2Match> matches;

  factory Cs2Profile.fromJson(Map<String, dynamic> json) {
    final ratings = json['ratings'] as Map<String, dynamic>?;
    return Cs2Profile(
      source: json['source'] == 'faceit' ? Cs2Source.faceit : Cs2Source.leetify,
      name: json['name'] as String? ?? 'Player',
      url: json['url'] as String? ?? '',
      id: json['id'] as String?,
      steam64: json['steam64'] as String?,
      avatar: json['avatar'] as String?,
      country: json['country'] as String?,
      region: json['region'] as String?,
      premier: _int(json['premier']),
      faceitLevel: _int(json['faceitLevel']),
      faceitElo: _int(json['faceitElo']),
      wingman: _int(json['wingman']),
      winrate: _double(json['winrate']),
      totalMatches: _int(json['totalMatches']),
      aim: _double(ratings?['aim']),
      positioning: _double(ratings?['positioning']),
      utility: _double(ratings?['utility']),
      matches: [
        for (final m in (json['matches'] as List? ?? const []))
          if (Cs2Match.fromJson(m as Map<String, dynamic>) case final match
              // Premier profiles: Premier matches only (the worker filters too; older caches may not).
              when json['source'] == 'faceit' || match.kind == 'premier')
            match,
      ],
    );
  }
}

/// One recent match: map, score, result, and the rank after it (Leetify) or K/D/A (FACEIT).
class Cs2Match {
  const Cs2Match({
    required this.id,
    this.finishedAt,
    this.kind,
    this.map,
    this.won,
    this.score,
    this.rank,
    this.kills,
    this.deaths,
    this.assists,
    this.adr,
  });

  final String id;
  final DateTime? finishedAt;

  /// premier / faceit / wingman / competitive / ...
  final String? kind;
  final String? map;

  /// Null for a tie or an unknown result.
  final bool? won;
  final List<int>? score;

  /// Rank after the match: CS Rating (Premier) or FACEIT Elo.
  final int? rank;
  final int? kills;
  final int? deaths;
  final int? assists;
  final double? adr;

  factory Cs2Match.fromJson(Map<String, dynamic> json) => Cs2Match(
        id: '${json['id']}',
        finishedAt: _time(json['finishedAt']),
        kind: json['kind'] as String?,
        map: json['map'] as String?,
        won: switch ('${json['outcome']}'.toLowerCase()) { 'win' => true, 'loss' || 'lose' || 'lost' => false, _ => null },
        score: (json['score'] as List?)?.map((v) => _int(v) ?? 0).toList(),
        rank: _int(json['rank']),
        kills: _int(json['kills']),
        deaths: _int(json['deaths']),
        assists: _int(json['assists']),
        adr: _double(json['adr']),
      );

  /// "Premier", "FACEIT", ...
  String get kindLabel => switch (kind) {
        'premier' => 'Premier',
        'faceit' => 'FACEIT',
        'wingman' => 'Wingman',
        'competitive' => 'Competitive',
        'hltv' => 'HLTV',
        null => 'Match',
        final k => k[0].toUpperCase() + k.substring(1),
      };
}

/// A CS2 match's scoreboard (GET /v1/cs2/<source>/matches/:id).
class Cs2Scoreboard {
  const Cs2Scoreboard({required this.source, required this.teams, required this.players, required this.statLabel, this.map});

  final Cs2Source source;
  final String? map;
  final List<({String id, bool? won, int? rounds})> teams;
  final List<Cs2ScoreboardPlayer> players;

  /// Leetify: "DPR" (its damage per round), FACEIT: "ADR".
  final String statLabel;

  factory Cs2Scoreboard.fromJson(Map<String, dynamic> json) => Cs2Scoreboard(
        source: json['source'] == 'faceit' ? Cs2Source.faceit : Cs2Source.leetify,
        map: json['map'] as String?,
        statLabel: json['statLabel'] as String? ?? 'ADR',
        teams: [
          for (final t in (json['teams'] as List? ?? const []))
            (id: '${(t as Map)['id']}', won: t['won'] as bool?, rounds: _int(t['roundsWon'])),
        ],
        players: [
          for (final p in (json['players'] as List? ?? const []))
            Cs2ScoreboardPlayer(
              id: (p as Map)['id'] as String?,
              name: p['name'] as String? ?? 'Player',
              team: '${p['team']}',
              kills: _int(p['kills']) ?? 0,
              deaths: _int(p['deaths']) ?? 0,
              assists: _int(p['assists']) ?? 0,
              stat: _int(p['stat']),
            ),
        ],
      );
}

class Cs2ScoreboardPlayer {
  const Cs2ScoreboardPlayer({required this.name, required this.team, required this.kills, required this.deaths, required this.assists, this.id, this.stat});

  /// Steam64 ID (Leetify) or FACEIT player id.
  final String? id;
  final String name;
  final String team;
  final int kills;
  final int deaths;
  final int assists;
  final int? stat;
}

/// CS Rating colours, in the game's bands (grey < 5,000 ... gold 30,000+).
Color premierColor(int rating) => switch (rating) {
      < 5000 => const Color(0xFFB0C3D9),
      < 10000 => const Color(0xFF5E98D9),
      < 15000 => const Color(0xFF4B69FF),
      < 20000 => const Color(0xFF8847FF),
      < 25000 => const Color(0xFFD32CE6),
      < 30000 => const Color(0xFFEB4B4B),
      _ => const Color(0xFFFFD700),
    };

/// FACEIT level colours (1 grey, 2-3 green, 4-7 yellow, 8-9 orange, 10 red).
Color faceitLevelColor(int level) => switch (level) {
      <= 1 => const Color(0xFFEEEEEE),
      <= 3 => const Color(0xFF1CE400),
      <= 7 => const Color(0xFFFFC800),
      <= 9 => const Color(0xFFFF6309),
      _ => const Color(0xFFFE1F00),
    };

/// Competitive / Wingman skill groups 1-18.
const cs2SkillGroups = [
  'Silver I', 'Silver II', 'Silver III', 'Silver IV', 'Silver Elite', 'Silver Elite Master',
  'Gold Nova I', 'Gold Nova II', 'Gold Nova III', 'Gold Nova Master',
  'Master Guardian I', 'Master Guardian II', 'Master Guardian Elite', 'Distinguished Master Guardian',
  'Legendary Eagle', 'Legendary Eagle Master', 'Supreme Master First Class', 'The Global Elite',
];

String? skillGroup(int? rank) => rank == null || rank < 1 || rank > 18 ? null : cs2SkillGroups[rank - 1];

/// CS2's colour in PhamiTracker.
const cs2Color = Color(0xFFDE9B35);

/// Leetify's pink, for its "View on Leetify" links (its guidelines).
const leetifyPink = Color(0xFFF84982);

/// FACEIT's orange, for "View on FACEIT".
const faceitOrange = Color(0xFFFF5500);


/// A CS2 session, counted from the recent matches each time (nothing is stored): matches ending
/// less than [gap] apart. The rating change per match is its rating after the match minus after
/// the one before it (Premier, or FACEIT Elo).
class Cs2Session {
  const Cs2Session(this.matches, this.deltas);

  /// A match ends 35-50 minutes after the last one when playing back to back (CS2 times are when
  /// a match finished), so 90 minutes keeps an evening in one session.
  static const gap = Duration(minutes: 90);

  /// Oldest first.
  final List<Cs2Match> matches;

  /// Rating change for each match (null when there's no rating to compare with).
  final List<int?> deltas;

  DateTime get start => matches.first.finishedAt!;
  DateTime get end => matches.last.finishedAt!;
  int get wins => matches.where((m) => m.won == true).length;
  int get losses => matches.where((m) => m.won == false).length;
  Iterable<int> get _known => deltas.nonNulls;

  /// Total rating change, null when no match had one.
  int? get net => _known.isEmpty ? null : _known.reduce((a, b) => a + b);
  int? get best => _known.isEmpty ? null : _known.reduce((a, b) => a > b ? a : b);
  int? get worst => _known.isEmpty ? null : _known.reduce((a, b) => a < b ? a : b);

  /// Rating after the last rated match, and before the first one with a known change.
  int? get endRating => [for (final m in matches.reversed) ?m.rank].firstOrNull;
  int? get startRating {
    for (final (i, m) in matches.indexed) {
      if (m.rank != null && deltas[i] != null) return m.rank! - deltas[i]!;
    }
    return null;
  }

  int? get kills => matches.any((m) => m.kills != null) ? matches.fold<int>(0, (s, m) => s + (m.kills ?? 0)) : null;
  int? get deaths => matches.any((m) => m.deaths != null) ? matches.fold<int>(0, (s, m) => s + (m.deaths ?? 0)) : null;

  bool isOver(DateTime now) => now.difference(end) >= gap;
}

/// The sessions in a profile's recent matches, newest first. [kind]: which rating the changes
/// follow ("premier" or "faceit"); other matches count as games without a change.
List<Cs2Session> cs2Sessions(List<Cs2Match> recent, {required String kind}) {
  final played = [for (final m in recent) if (m.finishedAt != null) m]..sort((a, b) => a.finishedAt!.compareTo(b.finishedAt!));
  // Each match's change against the previous match with that rating.
  final deltas = <int?>[];
  int? last;
  for (final m in played) {
    if (m.kind == kind && m.rank != null) {
      deltas.add(last == null ? null : m.rank! - last);
      last = m.rank;
    } else {
      deltas.add(null);
    }
  }
  final sessions = <Cs2Session>[];
  var end = played.length;
  for (var i = played.length - 1; i >= 0; i--) {
    if (i == 0 || played[i].finishedAt!.difference(played[i - 1].finishedAt!) >= Cs2Session.gap) {
      sessions.add(Cs2Session(played.sublist(i, end), deltas.sublist(i, end)));
      end = i;
    }
  }
  return sessions;
}

// The Counter-Strike soldier, traced from the logo. Counter-Strike is a trademark of Valve.
const cs2LogoSvg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 329.2 360"><path d="'
    'M164 0L186 0L188.7 2.5L196.4 6.5L202.2 12.5L206.2 18.8L208 23.8L211.7 26L209.2 39.5L208 40.5L202.7 4'
    '0.5L201.7 41.8L201.7 45L202.4 46L300.7 46.2L302.4 45.2L305.2 40.8L307 40.5L308 49.5L328.4 49.8L329.2'
    ' 53L308.7 53.8L308 54.8L307.2 64.2L250.7 64L249.7 65L246.7 77.2L244.4 81L249 102.5L248.2 104.8L229 1'
    '08.5L227.4 101L225 100L223.4 101.5L219.7 112.5L216.7 117.5L209.4 121.2L201.7 121.5L187.4 112.8L184.7'
    ' 113.2L178.7 119.8L178.7 121.2L181.7 124.5L182.7 127.5L166.2 159.2L159.7 161.2L158.7 162.5L158.2 167'
    '.5L159 179.2L167.7 192.5L182 217.2L196.4 245.5L196.7 249.8L194.7 260.5L167.7 328L158.7 336.2L157.2 3'
    '40.8L160.2 346.8L163.7 351L183 356.2L184.2 357.2L184.2 360L123.7 360L124.2 353.8L128 341.5L129.2 316'
    '.2L135 303.5L140.2 287L148.2 270.8L155 259.5L156 253.8L146 245.5L142.2 240.8L131.7 225.5L123.4 211.2'
    'L120 207.2L116.2 207.2L114.4 208.5L97.2 246L90.4 264.2L84.4 274.8L75 286L68.4 295.8L58 307.5L54 314.'
    '5L33.4 341.2L31.7 348L31.4 360L0 360L7.2 346.5L8 344L8 332.5L11.2 326L14 316.5L25.7 292.8L32 273L37.'
    '4 263.2L47 254.5L49.7 253L55.4 246L57.7 233.8L60.2 196L62 194.5L66.7 194.8L69.4 193.2L77.4 170.5L83.'
    '2 164.8L89.4 149.5L89.7 144.5L85.7 141.5L81.2 139.5L80.2 138.5L80.2 136.2L93 100.5L94.4 98.8L102 98.'
    '8L104.4 97.8L122.2 61L131 51.2L134 48.8L139.4 46.2L149.2 46.5L151.7 45.8L156.2 42L157 40L156.7 36.5L'
    '151 33.2L150.7 17L152 12L153.7 9.2L163 2Z'
    '"/></svg>';
