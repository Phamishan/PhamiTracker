import 'game.dart';
import 'player_query.dart';

/// Whose points: this week, or this split / act.
enum LeaderboardRange {
  week,
  split;

  String label(Game game) => this == week ? 'This week' : 'This ${game.periodNoun}';
}

/// One player on the leaderboard (POST /v1/leaderboard).
class LeaderboardRow {
  const LeaderboardRow({
    required this.game,
    required this.name,
    required this.platform,
    required this.delta,
    required this.games,
    required this.wins,
    required this.losses,
    this.me = false,
    this.tag,
    this.region,
    this.rank,
    this.image,
    this.score,
    this.lookupName,
    this.lookupTag,
  });

  final Game game;
  final bool me;
  final String name;
  final String? tag;
  final String platform;
  final String? region;
  final String? rank;
  final String? image;
  final int? score;

  /// The account name/tag to look them up by (can differ from the shown [name], e.g. an Apex
  /// display name), from older workers null.
  final String? lookupName;
  final String? lookupTag;

  /// Points won or lost in the range.
  final int delta;
  final int games;
  final int wins;
  final int losses;

  String get label => tag == null || tag!.isEmpty ? name : '$name#$tag';

  /// Their profile, looked up like a search: by account name, shown with their display name.
  PlayerQuery get query => PlayerQuery(
        game: game,
        name: lookupName ?? name,
        tag: lookupName == null ? tag : lookupTag,
        platform: platform,
        region: region,
      ).withDisplayName(label);

  factory LeaderboardRow.fromJson(Game game, Map<String, dynamic> json) => LeaderboardRow(
        game: game,
        me: json['me'] == true,
        name: json['name'] as String? ?? '?',
        tag: json['tag'] as String?,
        platform: json['platform'] as String? ?? game.defaultPlatform,
        region: json['region'] as String?,
        rank: json['rank'] as String?,
        image: json['image'] as String?,
        score: (json['score'] as num?)?.toInt(),
        delta: (json['delta'] as num?)?.toInt() ?? 0,
        games: (json['games'] as num?)?.toInt() ?? 0,
        wins: (json['wins'] as num?)?.toInt() ?? 0,
        losses: (json['losses'] as num?)?.toInt() ?? 0,
        lookupName: (json['lookup'] as Map?)?['name'] as String?,
        lookupTag: (json['lookup'] as Map?)?['tag'] as String?,
      );
}
