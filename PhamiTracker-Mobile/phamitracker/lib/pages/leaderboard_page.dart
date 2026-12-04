import 'package:flutter/material.dart';

import '../models/game.dart';
import '../models/leaderboard.dart';
import '../services/tracker_api.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/game_switcher.dart';
import '../widgets/rank_hero.dart';
import 'search_page.dart';

/// You and your favourites, one game at a time, ranked by points this week or this split/act.
/// (Points in different games aren't comparable, and CS2 isn't stored.)
class LeaderboardPage extends StatefulWidget {
  const LeaderboardPage({super.key, required this.initialGame});

  final Game initialGame;

  @override
  State<LeaderboardPage> createState() => _LeaderboardPageState();
}

class _LeaderboardPageState extends State<LeaderboardPage> {
  late Game _game = widget.initialGame;
  LeaderboardRange _range = LeaderboardRange.week;
  final Map<(Game, LeaderboardRange), List<LeaderboardRow>> _rows = {};
  String? _error;
  bool _loading = false;
  String? _opening;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_rows.isEmpty && !_loading) _load();
  }

  Future<void> _load({bool force = false}) async {
    final key = (_game, _range);
    if (!force && _rows.containsKey(key)) return;
    final state = AppScope.of(context);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await state.api.leaderboard(
        _game,
        range: _range.name,
        me: state.accounts[_game]?.playerId,
        players: state.favorites.where((q) => q.game == _game).toList(),
      );
      if (mounted) setState(() => _rows[key] = rows);
    } on TrackerApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _open(LeaderboardRow row) async {
    if (row.me) {
      Navigator.of(context).pop(); // you: back to your own home screen
      return;
    }
    if (_opening != null) return;
    setState(() => _opening = row.label);
    try {
      final summary = await row.query.run(AppScope.of(context).api);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => PlayerPage(query: row.query.withDisplayName(summary.name), initial: summary),
      ));
    } on TrackerApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final rows = _rows[(_game, _range)];
    final favourites = state.favorites.where((q) => q.game == _game).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Leaderboard')),
      body: RefreshIndicator(
        color: _game.glow,
        onRefresh: () => _load(force: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
          children: [
            GameSwitcher(
              selected: _game,
              linked: state.accounts.keys.toSet(),
              onChanged: (g) {
                setState(() => _game = g);
                _load();
              },
            ),
            const SizedBox(height: 14),
            SegmentToggle(
              values: LeaderboardRange.values,
              selected: _range,
              label: (r) => r.label(_game),
              onChanged: (r) {
                setState(() => _range = r);
                _load();
              },
            ),
            const SizedBox(height: 18),
            if (_error != null)
              TrackerCard(child: Text(_error!, style: const TextStyle(color: AppColors.textDim)))
            else if (rows == null)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator(strokeWidth: 2)))
            else if (rows.length <= (state.accounts[_game] == null ? 0 : 1) && favourites == 0)
              TrackerCard(
                child: Text(
                  'Favourite ${_game.title} players to see how you stack up. Find them in Search and tap the star.',
                  style: const TextStyle(color: AppColors.textDim, height: 1.4),
                ),
              )
            else
              TrackerCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      for (final (i, row) in rows.indexed) ...[
                        if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18, color: AppColors.border),
                        _Row(place: i + 1, row: row, loading: _opening == row.label, onTap: () => _open(row)),
                      ],
                    ],
                  ),
                ),
              ),
            if (_loading && rows != null) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator(minHeight: 2)),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.place, required this.row, required this.onTap, this.loading = false});

  final int place;
  final LeaderboardRow row;
  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final medal = switch (place) { 1 => AppColors.goal, 2 => const Color(0xFFC0C6D0), 3 => const Color(0xFFCD8B5A), _ => AppColors.textFaint };
    return InkWell(
      onTap: onTap,
      child: Container(
        color: row.me ? row.game.glow.withValues(alpha: 0.10) : null,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            SizedBox(width: 28, child: Text('$place', style: AppText.display(18, color: medal))),
            RankBadge(name: row.rank ?? '', imageUrl: row.image, size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(child: Text(row.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
                      if (row.me) ...[
                        const SizedBox(width: 6),
                        Text('YOU', style: AppText.label(size: 9, color: row.game.glow)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [?row.rank, '${row.games} ${row.games == 1 ? 'game' : 'games'}', if (row.games > 0) '${row.wins}W ${row.losses}L']
                        .join('  ·  ')
                        .toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.label(size: 9, color: AppColors.textFaint),
                  ),
                ],
              ),
            ),
            if (loading)
              const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))),
            Text(
              '${signed(row.delta)} ${row.game.unit}',
              style: AppText.display(16, color: row.delta == 0 ? AppColors.textDim : AppColors.delta(row.delta)),
            ),
          ],
        ),
      ),
    );
  }
}
