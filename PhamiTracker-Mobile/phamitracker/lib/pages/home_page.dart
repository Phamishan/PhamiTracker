import 'package:flutter/material.dart';

import '../models/account.dart';
import '../models/cs2.dart';
import '../models/game.dart';
import '../models/insights.dart';
import '../models/summary.dart';
import '../services/app_state.dart';
import '../services/tracker_api.dart';
import '../services/notification_service.dart';
import '../theme/app_theme.dart';
import '../widgets/celebration.dart';
import '../widgets/common.dart';
import '../widgets/game_logo.dart';
import '../widgets/game_switcher.dart';
import '../widgets/history_chart.dart';
import '../widgets/insight_cards.dart';
import '../widgets/match_list.dart';
import '../widgets/performance_card.dart';
import '../widgets/rank_hero.dart';
import '../widgets/stat_tiles.dart';
import 'games_page.dart';
import 'cs2_page.dart';
import 'goal_sheet.dart';
import 'leaderboard_page.dart';
import 'wrapped_page.dart';
import 'link_account_page.dart';
import 'match_page.dart';
import 'search_page.dart';
import 'settings_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final AppLifecycleListener _lifecycle;
  AppState? _state;

  @override
  void initState() {
    super.initState();
    // Only refresh on a timer while the app is on screen; the worker covers the rest.
    _lifecycle = AppLifecycleListener(
      onResume: () => _state?.startLive(),
      onPause: () => _state?.stopLive(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = AppScope.of(context);
    if (!identical(state, _state)) {
      _state = state;
      WidgetsBinding.instance.addPostFrameCallback((_) => state.startLive());
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _state?.stopLive();
    super.dispose();
  }

  Future<void> _open(AppState state, NotificationTarget target) => _openTarget(context, state, target);

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final game = state.game;
    // Rank up / goal reached since last time: celebrate once.
    if (state.celebration case final celebration?) {
      state.celebration = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showCelebration(context, celebration);
      });
    }
    // A tapped notification: open what it's about.
    if (state.opening case final target?) {
      state.opening = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(state, target);
      });
    }

    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: RefreshIndicator(
              color: state.cs2Tab ? cs2Color : game.glow,
              onRefresh: state.refreshAll,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
                    sliver: SliverList.list(
                      children: [
                        _Header(
                          name: state.cs2Tab
                              ? state.cs2Link?.name ?? state.accounts.values.firstOrNull?.name
                              : (state.account ?? state.accounts.values.firstOrNull)?.name ?? state.cs2Link?.name,
                          game: game,
                          cs2: state.cs2Tab,
                        ),
                        const SizedBox(height: 18),
                        GameSwitcher(
                          selected: game,
                          linked: state.accounts.keys.toSet(),
                          onChanged: state.selectGame,
                          onCs2: state.selectCs2,
                          cs2Selected: state.cs2Tab,
                          cs2Linked: state.cs2Link != null,
                          linkedFirst: true,
                        ),
                        const SizedBox(height: 18),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 280),
                          switchInCurve: Curves.easeOutCubic,
                          transitionBuilder: (child, animation) => FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(animation),
                              child: child,
                            ),
                          ),
                          child: KeyedSubtree(
                            key: ValueKey(state.cs2Tab ? 'cs2' : game),
                            child: state.cs2Tab
                                ? (state.cs2Link == null ? const Cs2LinkPrompt() : Cs2Dashboard(state: state))
                                : state.account == null
                                ? _LinkPrompt(game: game)
                                : _Dashboard(state: state),
                          ),
                        ),
                        if (game == Game.apex && !state.cs2Tab && state.apexMaps != null) ...[
                          const SectionTitle('Map Rotation'),
                          RotationCard(rotation: state.apexMaps!),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens what a tapped notification is about: a game's tab (already switched to), its Wrapped,
/// or a favourite's profile.
Future<void> _openTarget(BuildContext context, AppState state, NotificationTarget target) async {
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  switch (target.kind) {
    case 'wrapped':
      final game = target.game!;
      final account = state.accounts[game];
      if (account == null) return;
      if (state.summaries[game]?.split == null) await state.refresh(game);
      final split = state.summaries[game]?.split;
      if (split == null || split.games == 0) return;
      await navigator.push(MaterialPageRoute(builder: (_) => WrappedPage(game: game, period: split, player: account.displayName)));
    case 'player':
      final query = target.player!;
      try {
        final summary = await query.run(state.api);
        await navigator.push(MaterialPageRoute(builder: (_) => PlayerPage(query: query.withDisplayName(summary.name), initial: summary)));
      } on TrackerApiException catch (e) {
        messenger.showSnackBar(SnackBar(content: Text(e.message)));
      }
  }
}

class _Dashboard extends StatelessWidget {
  const _Dashboard({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final game = state.game;
    final summary = state.summary;
    final account = state.account!;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.error != null) ...[
          _ErrorBanner(message: state.error!),
          const SizedBox(height: 12),
        ],
        // Order: player, (VALORANT: performance), goal, today, last session, recent matches,
        // climb, this split/act, by legend/agent, by map. Apex's map rotation follows (HomePage).
        RankHero(game: game, summary: summary, accountName: account.displayName),
        if (game == Game.valorant && summary != null && Performance.from(summary.matches) != null) ...[
          const SectionTitle('Performance'),
          PerformanceCard(game: game, matches: summary.matches),
        ],
        const SizedBox(height: 12),
        GoalCard(game: game, goal: state.goal, summary: summary, onTap: () => showGoalSheet(context, game)),
        const SizedBox(height: 12),
        TodayTile(game: game, today: summary?.today ?? const TodayStats()),
        if (Session.all(summary?.matches ?? const [], game: game) case final sessions when sessions.isNotEmpty) ...[
          const SizedBox(height: 12),
          SessionsCard(game: game, sessions: sessions, player: account.displayName),
        ],
        SectionTitle(
          MatchList.title(summary?.matches.length ?? 0),
          trailing: state.isLoading(game)
              ? SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: game.glow))
              : null,
        ),
        MatchList(
          game: game,
          matches: summary?.matches ?? const [],
          onOpen: game.hasScoreboards
              ? (match) => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => MatchPage(game: game, match: match, region: account.region ?? 'eu', playerName: account.displayName),
                  ))
              : null,
        ),
        const SectionTitle('Your Climb'),
        HistoryChart(
          game: game,
          history: state.climb(game),
          range: state.climbRange(game),
          onRange: (range) => state.setClimbRange(game, range),
          goal: state.goal,
        ),
        if (summary?.split case final split?) ...[
          SectionTitle('This ${split.noun}'),
          SplitRecapCard(game: game, period: split, player: account.displayName),
          // Only in the split's / act's last week (that's also when "your Wrapped is ready" goes out).
          if (wrappedOpen(split)) ...[
            const SizedBox(height: 10),
            _WrappedButton(game: game, period: split, player: account.displayName),
          ],
          if (split.games > 0) ...[
            const SizedBox(height: 12),
            RecordsCard(game: game, period: split),
          ],
        ],
        if (summary?.previousSplit case final previous?) ...[
          SectionTitle('Last ${previous.noun}'),
          SplitRecapCard(game: game, period: previous, player: account.displayName, finished: true),
        ],
        // One range for both cards, so they always add up the same games.
        if (summary != null && (summary.characters.isNotEmpty || summary.maps.isNotEmpty)) ...[
          SectionTitle('By ${game.characterNoun}'),
          MapStatsCard(
            game: game,
            maps: state.breakdown(game)?.characters,
            range: state.statsRange(game),
            onRange: (range) => state.setStatsRange(game, range),
            onOpen: (stat) => _openGames(context, state, account, stat, byMap: false),
          ),
          SectionTitle('By ${game.mapNoun}'),
          MapStatsCard(
            game: game,
            maps: state.breakdown(game)?.maps,
            range: state.statsRange(game),
            onRange: (range) => state.setStatsRange(game, range),
            onOpen: (stat) => _openGames(context, state, account, stat, byMap: true),
          ),
        ],
      ],
    );
  }
}

/// Every game behind a By Legend / By Agent / By Map row, in the range the cards show.
void _openGames(BuildContext context, AppState state, TrackedAccount account, MapStat stat, {required bool byMap}) {
  final game = account.game;
  final range = state.statsRange(game);
  Navigator.of(context).push(MaterialPageRoute(
    builder: (_) => GamesPage(
      game: game,
      stat: stat,
      byMap: byMap,
      subtitle: range.label(game),
      load: () => state.api.gamesOn(account.playerId, name: stat.map, byMap: byMap, range: range),
      onOpenMatch: game.hasScoreboards
          ? (match) => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => MatchPage(game: game, match: match, region: account.region ?? 'eu', playerName: account.displayName),
              ))
          : null,
    ),
  ));
}

/// "▶ Split Wrapped" / "Act Wrapped", in the last week of the split / act.
class _WrappedButton extends StatelessWidget {
  const _WrappedButton({required this.game, required this.period, required this.player});

  final Game game;
  final PeriodStats period;
  final String player;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: game.glow,
        side: BorderSide(color: game.glow.withValues(alpha: 0.5)),
        minimumSize: const Size.fromHeight(46),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => WrappedPage(game: game, period: period, player: player),
      )),
      icon: const Icon(Icons.auto_awesome_rounded, size: 18),
      label: Text('${period.noun} Wrapped'.toUpperCase(), style: AppText.label(color: game.glow)),
    );
  }
}

/// The player name with round search and settings buttons, like PhamiJam's home header.
class _Header extends StatelessWidget {
  const _Header({required this.name, required this.game, this.cs2 = false});

  final String? name;
  final Game game;

  /// On the CS2 tab: search opens on CS2 too.
  final bool cs2;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            name ?? 'PhamiTracker',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppText.display(26, weight: FontWeight.w500),
          ),
        ),
        const SizedBox(width: 12),
        _RoundButton(
          icon: Icons.emoji_events_rounded,
          tooltip: 'Leaderboard',
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LeaderboardPage(initialGame: game))),
        ),
        const SizedBox(width: 8),
        _RoundButton(
          icon: Icons.search_rounded,
          tooltip: 'Search player',
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => SearchPage(initialGame: game, initialCs2: cs2))),
        ),
        const SizedBox(width: 8),
        _RoundButton(
          icon: Icons.settings_rounded,
          tooltip: 'Settings',
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tooltip, required this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: AppColors.surfaceHigh,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(dimension: 48, child: Icon(icon, color: AppColors.text)),
        ),
      ),
    );
  }
}

class _LinkPrompt extends StatelessWidget {
  const _LinkPrompt({required this.game});

  final Game game;

  @override
  Widget build(BuildContext context) {
    return TrackerCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GameLogo(game, size: 40, color: game.glow),
          const SizedBox(height: 14),
          Text('TRACK YOUR ${game.title.toUpperCase()} RANK', style: AppText.display(22)),
          const SizedBox(height: 8),
          Text(
            'Link your account and every ranked game is logged in the cloud, minute by minute, '
            'even when the app is closed. Then set a goal and add the widgets to your home screen.',
            style: const TextStyle(color: AppColors.textDim, height: 1.4),
          ),
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: GradientButton(
              game: game,
              label: 'Link ${game.title} account',
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => LinkAccountPage(game: game)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.loss.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.loss.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.wifi_tethering_error_rounded, color: AppColors.loss),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: const TextStyle(fontWeight: FontWeight.w600))),
        ],
      ),
    );
  }
}

class GradientButton extends StatelessWidget {
  const GradientButton({super.key, required this.game, required this.label, required this.onPressed, this.busy = false});

  final Game game;
  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: onPressed == null ? 0.6 : 1,
      child: DecoratedBox(
        decoration: BoxDecoration(color: game.glow, borderRadius: BorderRadius.circular(16)),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: busy ? null : onPressed,
            child: SizedBox(
              height: 54,
              child: Center(
                child: busy
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                    : Text(label.toUpperCase(), style: AppText.label(color: Colors.white, size: 14)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
