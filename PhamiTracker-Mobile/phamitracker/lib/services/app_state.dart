import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import '../models/cs2.dart';
import '../models/game.dart';
import '../models/player_query.dart';
import '../models/ranks.dart';
import '../models/summary.dart';
import 'live_activity.dart';
import 'notification_service.dart';
import 'tracker_api.dart';
import 'widget_bridge.dart';

/// App-wide state: which game is showing, linked accounts, goals and the latest summaries.
class AppState extends ChangeNotifier {
  AppState({
    required this.api,
    required this._prefs,
    WidgetBridge? widgets,
    LiveActivityService? liveActivities,
    NotificationService? notifications,
  }) : _widgets = widgets ?? WidgetBridge(),
       liveActivities = liveActivities ?? LiveActivityService(),
       notifications = notifications ?? NotificationService() {
    _load();
    this.notifications.listen(_opened);
  }

  /// A tapped notification for the home screen to open (it clears it).
  NotificationTarget? opening;

  void _opened(NotificationTarget target) {
    // The game's tab first, so the Wrapped / goal shows on the right one.
    final game = target.game;
    if (target.kind != 'player' && game != null) selectGame(game);
    opening = target;
    notifyListeners();
  }

  /// How often the open app re-asks the worker. The worker polls the game APIs every minute
  /// regardless; this just keeps the screen in step with it.
  static const liveInterval = Duration(seconds: 30);

  final TrackerApi api;
  final SharedPreferences _prefs;
  final WidgetBridge _widgets;
  final LiveActivityService liveActivities;
  final NotificationService notifications;

  /// Push notifications about favourites (Settings). The worker sends them.
  bool notificationsEnabled = false;
  String? _pushToken;

  /// Search: the last few players looked up, and starred ones. Newest first.
  final List<PlayerQuery> recentSearches = [];
  final List<PlayerQuery> favorites = [];
  static const maxRecentSearches = 8;

  /// Automatic Live Activity (Settings). The worker starts it when you start playing.
  bool liveActivityEnabled = false;

  Game _game = Game.apex;
  final Map<Game, TrackedAccount> accounts = {};
  final Map<Game, RankGoal> goals = {};
  final Map<Game, PlayerSummary> summaries = {};
  final Map<Game, String> errors = {};
  final Set<Game> _loading = {};
  MapRotation? apexMaps;
  Timer? _timer;
  final Map<Game, ClimbRange> _climbRange = {};
  final Map<(Game, ClimbRange), List<DayPoint>> _climb = {};
  final Map<Game, StatsRange> _statsRange = {};
  final Map<Game, Breakdown> _allTime = {};

  Game get game => _game;
  TrackedAccount? get account => accounts[_game];
  PlayerSummary? get summary => summaries[_game];
  RankGoal? get goal => goals[_game];
  String? get error => errors[_game];
  bool isLoading(Game game) => _loading.contains(game);

  ClimbRange climbRange(Game game) => _climbRange[game] ?? ClimbRange.twoWeeks;

  /// Points for the climb chart in the chosen range (null while loading). 14 days comes with
  /// the summary; other ranges are fetched on demand.
  List<DayPoint>? climb(Game game) {
    final range = climbRange(game);
    return range == ClimbRange.twoWeeks
        ? summaries[game]?.history
        : _climb[(game, range)];
  }

  StatsRange statsRange(Game game) => _statsRange[game] ?? StatsRange.split;

  /// By Legend/Agent and By Map in the chosen range (null while "All" loads). This split/act
  /// comes with the summary; all time is fetched on demand.
  Breakdown? breakdown(Game game) {
    final summary = summaries[game];
    if (summary == null) return null;
    return statsRange(game) == StatsRange.split
        ? Breakdown(maps: summary.maps, characters: summary.characters)
        : _allTime[game];
  }

  Future<void> setStatsRange(Game game, StatsRange range) async {
    _statsRange[game] = range;
    await _prefs.setString('stats.${game.id}', range.name);
    notifyListeners();
    await _loadBreakdown(game);
  }

  Future<void> _loadBreakdown(Game game, {bool force = false}) async {
    final account = accounts[game];
    if (account == null || statsRange(game) != StatsRange.all) return;
    if (!force && _allTime.containsKey(game)) return;
    try {
      _allTime[game] = await api.breakdown(account.playerId);
      notifyListeners();
    } on TrackerApiException {
      // Keep whatever we had; the cards show a loading state if there's nothing.
    }
  }

  Future<void> setClimbRange(Game game, ClimbRange range) async {
    _climbRange[game] = range;
    await _prefs.setString('climb.${game.id}', range.name);
    notifyListeners();
    await _loadClimb(game);
  }

  Future<void> _loadClimb(Game game, {bool force = false}) async {
    final range = climbRange(game);
    final account = accounts[game];
    if (account == null || range == ClimbRange.twoWeeks) return;
    if (!force && _climb.containsKey((game, range))) return;
    try {
      _climb[(game, range)] = await api.history(account.playerId, range.days);
      notifyListeners();
    } on TrackerApiException {
      // Keep whatever we had; the chart shows a loading state if there's nothing.
    }
  }

  void _load() {
    _game = Game.fromId(_prefs.getString('game'));
    cs2Tab = _prefs.getString('game') == 'cs2';
    final cs2 = _prefs.getString('cs2.link');
    if (cs2 != null)
      cs2Link = Cs2Link.fromJson(jsonDecode(cs2) as Map<String, dynamic>);
    final view = _prefs.getString('cs2.view');
    if (view != null)
      _cs2View = view == 'faceit' ? Cs2Source.faceit : Cs2Source.leetify;
    for (final game in Game.values) {
      final account = _prefs.getString('account.${game.id}');
      if (account != null)
        accounts[game] = TrackedAccount.fromJson(
          jsonDecode(account) as Map<String, dynamic>,
        );
      _climbRange[game] = ClimbRange.fromName(
        _prefs.getString('climb.${game.id}'),
      );
      _statsRange[game] = StatsRange.fromName(
        _prefs.getString('stats.${game.id}'),
      );
      final goal = _prefs.getString('goal.${game.id}');
      if (goal != null)
        goals[game] = RankGoal.fromJson(
          jsonDecode(goal) as Map<String, dynamic>,
        );
    }
    List<PlayerQuery> queries(String key) => [
      for (final q in jsonDecode(_prefs.getString(key) ?? '[]') as List)
        PlayerQuery.fromJson(q as Map<String, dynamic>),
    ];
    recentSearches.addAll(queries('search.recent'));
    favorites.addAll(queries('search.favorites'));

    liveActivityEnabled = _prefs.getBool('live.enabled') ?? false;
    notificationsEnabled = _prefs.getBool('notify.enabled') ?? false;
    _pushToken = _prefs.getString('notify.token');
    // iOS can change the token; re-register quietly on every launch (no prompt once allowed).
    if (notificationsEnabled) unawaited(_refreshPushToken());
  }

  // MARK: Search history

  void addRecentSearch(PlayerQuery query) {
    recentSearches
      ..removeWhere((q) => q.key == query.key)
      ..insert(0, query);
    if (recentSearches.length > maxRecentSearches)
      recentSearches.removeRange(maxRecentSearches, recentSearches.length);
    // Keep a favourite's name in step with how the API spells it.
    final fav = favorites.indexWhere((q) => q.key == query.key);
    if (fav >= 0) favorites[fav] = query;
    _saveSearches();
  }

  void removeRecentSearch(PlayerQuery query) {
    recentSearches.removeWhere((q) => q.key == query.key);
    _saveSearches();
  }

  void clearRecentSearches() {
    recentSearches.clear();
    _saveSearches();
  }

  bool isFavorite(PlayerQuery query) =>
      favorites.any((q) => q.key == query.key);

  void toggleFavorite(PlayerQuery query) {
    if (isFavorite(query)) {
      favorites.removeWhere((q) => q.key == query.key);
    } else {
      favorites.insert(0, query);
    }
    _saveSearches();
    unawaited(_syncNotifications());
  }

  // MARK: Notifications

  /// Returns false (and stays off) if iOS notifications aren't allowed for PhamiTracker.
  Future<bool> setNotificationsEnabled(bool enabled) async {
    if (enabled) {
      final token = await notifications.requestToken();
      if (token == null) return false;
      _pushToken = token;
      await _prefs.setString('notify.token', token);
    }
    notificationsEnabled = enabled;
    await _prefs.setBool('notify.enabled', enabled);
    notifyListeners();
    if (enabled) {
      await _syncNotifications();
    } else if (_pushToken case final token?) {
      // Fully off: the worker forgets this phone and its favourites.
      unawaited(api.unregisterNotifications(token).catchError((Object _) {}));
    }
    return true;
  }

  Future<void> _refreshPushToken() async {
    final token = await notifications.requestToken();
    if (token != null && token != _pushToken) {
      _pushToken = token;
      await _prefs.setString('notify.token', token);
    }
    await _syncNotifications();
  }

  /// Sends the current favourites to the worker (call after they change).
  /// Favourites the worker couldn't find (shown in Settings).
  List<PlayerQuery> missingFavorites = const [];

  /// A failed sync waiting to be retried (after 30 s, 2 min, then 10 min, and on every app resume).
  bool _syncPending = false;
  int _syncAttempts = 0;
  Timer? _syncRetry;
  static const _syncBackoff = [
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
  ];

  Future<void> _syncNotifications() async {
    final token = _pushToken;
    if (!notificationsEnabled || token == null) return;
    _syncRetry?.cancel();
    try {
      missingFavorites = await api.registerNotifications(
        token,
        sandbox: !kReleaseMode,
        follows: favorites,
        goals: [
          for (final MapEntry(key: game, value: goal) in goals.entries)
            if (accounts[game] case final account?)
              {
                'playerId': account.playerId,
                'label': goal.label,
                'targetScore': goal.targetScore,
              },
        ],
        accounts: [
          for (final MapEntry(key: game, value: account) in accounts.entries)
            {'game': game.id, 'playerId': account.playerId},
        ],
      );
      _syncPending = false;
      _syncAttempts = 0;
      notifyListeners();
    } on TrackerApiException {
      // Offline or the worker is down: try again shortly, and whenever the app comes back.
      _syncPending = true;
      final wait =
          _syncBackoff[_syncAttempts.clamp(0, _syncBackoff.length - 1)];
      _syncAttempts++;
      _syncRetry = Timer(wait, () => unawaited(_syncNotifications()));
    }
  }

  void _saveSearches() {
    _prefs.setString(
      'search.recent',
      jsonEncode([for (final q in recentSearches) q.toJson()]),
    );
    _prefs.setString(
      'search.favorites',
      jsonEncode([for (final q in favorites) q.toJson()]),
    );
    notifyListeners();
  }

  // MARK: Live Activity

  /// Returns false (and stays off) when iOS doesn't allow it: older than 17.2, or Live
  /// Activities turned off for PhamiTracker in iOS Settings.
  Future<bool> setLiveActivityEnabled(bool enabled) async {
    if (enabled &&
        !(await liveActivities.supported() && await liveActivities.allowed()))
      return false;
    liveActivityEnabled = enabled;
    await _prefs.setBool('live.enabled', enabled);
    notifyListeners();
    await _syncLive();
    return true;
  }

  /// Saves the accounts for native code first (it reads them from the App Group), then
  /// registers or unregisters this phone with the worker.
  Future<void> _syncLive() async {
    await _widgets.sync(
      config: api.config,
      accounts: accounts,
      goals: goals,
      summaries: summaries,
    );
    await liveActivities.setEnabled(liveActivityEnabled);
  }

  /// A Predator goal follows the live cutoff, which moves all split.
  void _followPredatorCutoff(Game game) {
    final goal = goals[game];
    final cutoff = summaries[game]?.predator?.cutoff;
    if (goal == null ||
        goal.label != apexPredatorGoal ||
        cutoff == null ||
        cutoff == goal.targetScore)
      return;
    final updated = RankGoal(
      label: goal.label,
      targetScore: cutoff,
      startScore: goal.startScore.clamp(0, cutoff),
    );
    goals[game] = updated;
    _prefs.setString('goal.${game.id}', jsonEncode(updated.toJson()));
    unawaited(_syncNotifications());
  }

  // MARK: Celebration

  /// A rank up or reached goal to celebrate on screen. The home page shows it once, then calls
  /// [dismissCelebration].
  Celebration? celebration;

  void dismissCelebration() {
    celebration = null;
    notifyListeners();
  }

  /// Compares the new summary with the last rank this phone showed. First load just remembers it.
  void _checkCelebration(Game game) {
    final s = summaries[game];
    final score = s?.score;
    if (s == null || score == null) return;
    final rank = s.rankLabel ?? s.rank.name ?? '';
    final key = 'seen.${game.id}';
    final seen = _prefs.getString(key);
    _prefs.setString(key, jsonEncode({'rank': rank, 'score': score}));
    if (seen == null) return;
    final before = jsonDecode(seen) as Map<String, dynamic>;
    final beforeScore = (before['score'] as num).toInt();
    if (score <= beforeScore) return; // dropped, or nothing new
    // Season/act resets aren't a climb.
    if (s.matches.isNotEmpty && s.matches.first.isAdjustment) return;
    final goal = goals[game];
    if (goal != null &&
        score >= goal.targetScore &&
        beforeScore < goal.targetScore) {
      celebration = Celebration(
        game: game,
        title: 'Goal reached',
        rank: goal.label,
        image: goalIconUrl(game, goal.targetScore, label: goal.label),
      );
    } else if (rank != before['rank']) {
      celebration = Celebration(
        game: game,
        title: 'Rank up',
        rank: rank,
        image: s.rank.image,
      );
    }
  }

  /// Starts the live refresh loop (call while the app is in the foreground).
  void startLive() {
    _timer?.cancel();
    // Favourites that didn't reach the worker last time: try again now the app is back.
    if (_syncPending) unawaited(_syncNotifications());
    refresh();
    _timer = Timer.periodic(liveInterval, (_) => refresh());
  }

  void stopLive() {
    _timer?.cancel();
    _timer = null;
  }

  void selectGame(Game game) {
    if (game == _game && !cs2Tab) return;
    _game = game;
    cs2Tab = false;
    _prefs.setString('game', game.id);
    notifyListeners();
    refresh();
  }

  // MARK: CS2
  //
  // CS2 is looked up live (Leetify's guidelines don't allow storing its data), so it isn't one of
  // the tracked [Game]s: it has its own tab, link and dashboard, and only the link is saved.

  /// The CS2 tab is showing (instead of [game]).
  bool cs2Tab = false;
  Cs2Link? cs2Link;

  /// Your CS2 player (Premier and FACEIT), fetched fresh (kept in memory only).
  Cs2Player? cs2Player;

  /// Which side the CS2 tab shows (remembered).
  Cs2Source get cs2View =>
      _cs2View ?? cs2Player?.sources.first ?? Cs2Source.leetify;
  Cs2Source? _cs2View;

  /// Your profile on the side the CS2 tab shows.
  Cs2Profile? get cs2Profile => cs2Player?.of(cs2View);

  void setCs2View(Cs2Source source) {
    if (_cs2View == source) return;
    _cs2View = source;
    _prefs.setString('cs2.view', source.id);
    notifyListeners();
  }

  String? cs2Error;
  bool cs2Loading = false;
  DateTime? _cs2FetchedAt;

  void selectCs2() {
    if (cs2Tab) return;
    cs2Tab = true;
    _prefs.setString('game', 'cs2');
    notifyListeners();
    refreshCs2();
  }

  /// Looks the player up (both sides) and remembers them as you. Throws [TrackerApiException] if
  /// neither Leetify nor FACEIT has them.
  Future<void> linkCs2(String query) async {
    final player = await api.cs2Player(query.trim());
    cs2Link = Cs2Link(
      source: player.sources.first,
      query: query.trim(),
      name: player.name,
    );
    cs2Player = player;
    cs2Error = null;
    _cs2FetchedAt = DateTime.now();
    cs2Tab = true;
    await _prefs.setString('cs2.link', jsonEncode(cs2Link!.toJson()));
    await _prefs.setString('game', 'cs2');
    notifyListeners();
  }

  Future<void> unlinkCs2() async {
    cs2Link = null;
    cs2Player = null;
    cs2Error = null;
    await _prefs.remove('cs2.link');
    notifyListeners();
  }

  /// Fetches your CS2 profile again. The worker caches it for 10 minutes, so the 30-second live
  /// refresh only asks every couple of minutes unless [force]d (pull to refresh).
  Future<void> refreshCs2({bool force = false}) async {
    final link = cs2Link;
    if (link == null || cs2Loading) return;
    final fetched = _cs2FetchedAt;
    if (!force &&
        cs2Player != null &&
        fetched != null &&
        DateTime.now().difference(fetched) < const Duration(minutes: 2))
      return;
    cs2Loading = true;
    notifyListeners();
    try {
      cs2Player = await api.cs2Player(link.query);
      cs2Error = null;
      _cs2FetchedAt = DateTime.now();
    } on TrackerApiException catch (e) {
      cs2Error = e.message;
    } finally {
      cs2Loading = false;
      notifyListeners();
    }
  }

  Future<void> refresh([Game? which]) async {
    if (which == null && cs2Tab) return refreshCs2();
    final game = which ?? _game;
    final account = accounts[game];
    final loads = <Future<void>>[];
    if (game == Game.apex) loads.add(_loadApexMaps());
    if (account != null && !_loading.contains(game)) {
      _loading.add(game);
      notifyListeners();
      loads.add(() async {
        try {
          summaries[game] = await api.summary(account.playerId, refresh: true);
          errors.remove(game);
          _followPredatorCutoff(game);
          _checkCelebration(game);
        } on TrackerApiException catch (e) {
          errors[game] = e.message;
        } finally {
          _loading.remove(game);
        }
      }());
    }
    await Future.wait(loads);
    // Longer chart ranges barely move minute to minute: load them once here, and again only
    // on pull-to-refresh ([refreshAll]).
    if (account != null) unawaited(_loadClimb(game));
    if (account != null) unawaited(_loadBreakdown(game));
    notifyListeners();
    _syncWidgets();
  }

  /// Pull-to-refresh: everything, including the selected chart range.
  Future<void> refreshAll() async {
    if (cs2Tab) return refreshCs2(force: true);
    await Future.wait([
      refresh(),
      _loadClimb(_game, force: true),
      _loadBreakdown(_game, force: true),
    ]);
  }

  Future<void> _loadApexMaps() async {
    try {
      apexMaps = await api.apexMaps();
    } on TrackerApiException {
      // The rotation is a nice-to-have; keep showing the last one.
    }
  }

  Future<void> link({
    required Game game,
    required String name,
    String? tag,
    required String platform,
    String? region,
  }) async {
    final account = await api.link(
      game: game,
      name: name,
      tag: tag,
      platform: platform,
      region: region,
    );
    final previous = accounts[game];
    accounts[game] = account;
    summaries.remove(game);
    _climb.removeWhere((key, _) => key.$1 == game);
    _allTime.remove(game);
    errors.remove(game);
    if (previous?.playerId != account.playerId) {
      goals.remove(game);
      await _prefs.remove('goal.${game.id}');
    }
    await _prefs.setString('account.${game.id}', jsonEncode(account.toJson()));
    _game = game;
    await _prefs.setString('game', game.id);
    notifyListeners();
    await refresh(game);
    if (liveActivityEnabled) await _syncLive();
    unawaited(_syncNotifications());
  }

  Future<void> unlink(Game game) async {
    final account = accounts.remove(game);
    summaries.remove(game);
    _climb.removeWhere((key, _) => key.$1 == game);
    _allTime.remove(game);
    goals.remove(game);
    errors.remove(game);
    await _prefs.remove('account.${game.id}');
    await _prefs.remove('goal.${game.id}');
    notifyListeners();
    _syncWidgets();
    if (liveActivityEnabled) unawaited(_syncLive());
    unawaited(_syncNotifications());
    if (account != null) {
      // Lets the worker stop polling it. Not fatal if it fails: it goes idle after a few weeks.
      unawaited(api.unlink(account.playerId).catchError((Object _) {}));
    }
  }

  Future<void> setGoal(
    Game game, {
    required String label,
    required int targetScore,
  }) async {
    final current = summaries[game]?.score ?? 0;
    final goal = RankGoal(
      label: label,
      targetScore: targetScore,
      startScore: current.clamp(0, targetScore),
    );
    goals[game] = goal;
    await _prefs.setString('goal.${game.id}', jsonEncode(goal.toJson()));
    notifyListeners();
    _syncWidgets();
    unawaited(_syncNotifications());
  }

  Future<void> clearGoal(Game game) async {
    goals.remove(game);
    await _prefs.remove('goal.${game.id}');
    notifyListeners();
    _syncWidgets();
    unawaited(_syncNotifications());
  }

  void _syncWidgets() {
    unawaited(
      _widgets.sync(
        config: api.config,
        accounts: accounts,
        goals: goals,
        summaries: summaries,
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

/// Something worth confetti: a rank up or a reached goal.
class Celebration {
  const Celebration({
    required this.game,
    required this.title,
    required this.rank,
    this.image,
  });

  final Game game;
  final String title;
  final String rank;
  final String? image;
}
