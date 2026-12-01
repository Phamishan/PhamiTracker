import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/cs2.dart';
import '../services/app_state.dart';
import '../services/tracker_api.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/insight_cards.dart';
import '../widgets/match_list.dart' show matchDate;
import 'compare_page.dart' show CompareRow;

final _number = NumberFormat.decimalPattern();

Future<void> _open(String url) async {
  if (url.isEmpty) return;
  await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
}

/// Looking up a CS2 player, as the Search page's CS2 tab: Premier and more from Leetify (Steam
/// link / ID), or FACEIT (nickname). Live lookups only: Leetify's guidelines don't allow storing
/// its data, so CS2 isn't tracked.
class Cs2SearchPanel extends StatefulWidget {
  const Cs2SearchPanel({super.key});

  @override
  State<Cs2SearchPanel> createState() => _Cs2SearchPanelState();
}

class _Cs2SearchPanelState extends State<Cs2SearchPanel> {
  final _query = TextEditingController();
  Cs2Source _source = Cs2Source.leetify;
  bool _busy = false;
  String? _error;

  /// The last few lookups ({source, q, name}), on this phone only (what was searched, no data).
  List<Map<String, String>> _recent = [];
  static const _recentKey = 'cs2.recent';

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((prefs) {
      final saved = jsonDecode(prefs.getString(_recentKey) ?? '[]') as List;
      if (mounted) setState(() => _recent = [for (final r in saved) Map<String, String>.from(r as Map)]);
    });
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _remember(Cs2Source source, String q, String name) async {
    _recent = [
      {'source': source.id, 'q': q, 'name': name},
      ..._recent.where((r) => !(r['source'] == source.id && r['q']!.toLowerCase() == q.toLowerCase())),
    ].take(8).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_recentKey, jsonEncode(_recent));
    if (mounted) setState(() {});
  }

  Future<void> _search(Cs2Source source, String q) async {
    q = q.trim();
    if (q.isEmpty) {
      setState(() => _error = source == Cs2Source.leetify ? 'Paste a Steam profile link or Steam ID.' : 'Enter a FACEIT nickname.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final profile = await AppScope.of(context).api.cs2Profile(source, q);
      await _remember(source, q, profile.name);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => Cs2ProfilePage(profile: profile, query: q)));
    } on TrackerApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Cs2SourceFields(
          source: _source,
          controller: _query,
          onSource: (s) => setState(() {
            _source = s;
            _error = null;
          }),
          onSubmitted: (q) => _search(_source, q),
        ),
        if (_error != null) ...[
          const SizedBox(height: 18),
          Text(_error!, style: const TextStyle(color: AppColors.loss, fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: 28),
        Cs2Button(label: 'Search', busy: _busy, onPressed: () => _search(_source, _query.text)),
        const SizedBox(height: 14),
        Text(
          _source == Cs2Source.leetify
              ? 'Premier rating, FACEIT, Wingman, aim and recent matches for players on Leetify. Paste their Steam profile link.'
              : 'FACEIT Elo, level and recent matches for any FACEIT player.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.4),
        ),
        if (_recent.isNotEmpty) ...[
          const SectionTitle('Recent'),
          TrackerCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final (i, r) in _recent.indexed) ...[
                    if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18, color: AppColors.border),
                    ListTile(
                      onTap: _busy ? null : () => _search(r['source'] == 'faceit' ? Cs2Source.faceit : Cs2Source.leetify, r['q']!),
                      leading: const Icon(Icons.gps_fixed_rounded, size: 20, color: cs2Color),
                      title: Text(r['name'] ?? r['q']!, style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text((r['source'] == 'faceit' ? 'FACEIT' : 'Leetify').toUpperCase(), style: AppText.label(size: 9, color: AppColors.textFaint)),
                      trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.textFaint),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
        if (_source == Cs2Source.leetify) ...[const SizedBox(height: 24), const LeetifyAttribution()],
      ],
    );
  }
}

/// The source switch (Leetify / FACEIT) and what to look up, for search and linking.
class Cs2SourceFields extends StatelessWidget {
  const Cs2SourceFields({super.key, required this.source, required this.controller, required this.onSource, required this.onSubmitted});

  final Cs2Source source;
  final TextEditingController controller;
  final ValueChanged<Cs2Source> onSource;
  final ValueChanged<String> onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: controller,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(labelText: source.hint, prefixIcon: const Icon(Icons.search_rounded)),
          onSubmitted: onSubmitted,
        ),
        const SectionTitle('Source'),
        SegmentToggle(
          values: Cs2Source.values,
          selected: source,
          label: (s) => s == Cs2Source.leetify ? 'Premier · Leetify' : 'FACEIT',
          onChanged: onSource,
        ),
      ],
    );
  }
}

/// The games' button (GradientButton in home_page.dart), in CS2's colour.
class Cs2Button extends StatelessWidget {
  const Cs2Button({super.key, required this.label, required this.onPressed, this.busy = false});

  final String label;
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: cs2Color, borderRadius: BorderRadius.circular(16)),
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
    );
  }
}

/// "Data provided by Leetify": Leetify's official badge (its guidelines: the primary, white and
/// pink one on dark backgrounds, unmodified), linking to leetify.com.
class LeetifyAttribution extends StatelessWidget {
  const LeetifyAttribution({super.key, this.height = 34, this.linked = true});

  final double height;

  /// Off inside a shared image, where there's nothing to tap.
  final bool linked;

  static const asset = 'assets/leetify/Leetify Badge White Large.png';

  @override
  Widget build(BuildContext context) {
    final badge = Image.asset(
      asset,
      height: height,
      semanticLabel: 'Data provided by Leetify',
      errorBuilder: (_, _, _) => Text('Data provided by Leetify', style: AppText.label(color: AppColors.textDim, size: 11)),
    );
    return Center(child: linked ? GestureDetector(onTap: () => _open('https://leetify.com/'), child: badge) : badge);
  }
}

/// "View on Leetify" / "View on FACEIT": back to the source of the data shown.
class _ViewOn extends StatelessWidget {
  const _ViewOn({required this.source, required this.url});

  final Cs2Source source;
  final String url;

  @override
  Widget build(BuildContext context) {
    final color = source == Cs2Source.leetify ? leetifyPink : faceitOrange;
    return Center(
      child: TextButton(
        onPressed: () => _open(url),
        child: Text(
          'View on ${source.label}',
          style: TextStyle(color: color, fontWeight: FontWeight.w700, decoration: TextDecoration.underline, decorationColor: color),
        ),
      ),
    );
  }
}

/// A CS2 player's page.
class Cs2ProfilePage extends StatefulWidget {
  const Cs2ProfilePage({super.key, required this.profile, required this.query});

  final Cs2Profile profile;

  /// What was searched (to refresh).
  final String query;

  @override
  State<Cs2ProfilePage> createState() => _Cs2ProfilePageState();
}

class _Cs2ProfilePageState extends State<Cs2ProfilePage> {
  late Cs2Profile _p = widget.profile;

  Future<void> _refresh() async {
    try {
      final p = await AppScope.of(context).api.cs2Profile(_p.source, widget.query);
      if (mounted) setState(() => _p = p);
    } on TrackerApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  void _openMatch(Cs2Match m) => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => Cs2MatchPage(source: _p.source, match: m, playerId: _p.source == Cs2Source.leetify ? _p.steam64 : _p.id),
      ));

  @override
  Widget build(BuildContext context) {
    final p = _p;
    final leetify = p.source == Cs2Source.leetify;
    final state = AppScope.of(context);
    final mine = state.cs2Profile;
    // Head to head: your linked profile, from the same source, against someone else.
    final canCompare = mine != null && mine.source == p.source && mine.id != p.id;
    return Scaffold(
      appBar: AppBar(
        title: Text(p.name),
        actions: [
          if (canCompare)
            IconButton(
              tooltip: 'Compare with you',
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => Cs2ComparePage(me: mine, them: p))),
              icon: const Icon(Icons.compare_arrows_rounded, color: AppColors.textDim),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: cs2Color,
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
          children: [
            _Header(profile: p),
            if (p.matches.isNotEmpty) ...[
              const SizedBox(height: 12),
              Cs2SessionsCard(profile: p, player: p.name),
            ],
            if (leetify && (p.aim != null || p.positioning != null || p.utility != null)) ...[
              const SectionTitle('Leetify ratings'),
              TrackerCard(
                child: FactGrid(columns: 3, [
                  // Leetify's 0-100 scores, named and shown as Leetify does ("Aim 78", no %).
                  Fact('Aim', p.aim == null ? '—' : '${p.aim!.round()}'),
                  Fact('Positioning', p.positioning == null ? '—' : '${p.positioning!.round()}'),
                  Fact('Utility', p.utility == null ? '—' : '${p.utility!.round()}'),
                ]),
              ),
            ],
            if (p.competitive.isNotEmpty) ...[
              const SectionTitle('Competitive'),
              TrackerCard(
                child: Column(
                  children: [
                    for (final (i, c) in p.competitive.indexed) ...[
                      if (i > 0) const Divider(height: 18, color: AppColors.border),
                      Row(
                        children: [
                          Expanded(child: Text(c.map.toUpperCase(), style: AppText.display(14))),
                          Text(skillGroup(c.rank) ?? '${c.rank}', style: AppText.label(size: 11, color: AppColors.text)),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
            SectionTitle(p.matches.isEmpty ? 'Recent Matches' : 'Recent Matches · ${p.matches.length}'),
            if (p.matches.isEmpty)
              const TrackerCard(child: Text('No recent matches.', style: TextStyle(color: AppColors.textDim)))
            else
              TrackerCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final (i, m) in p.matches.indexed) ...[
                      if (i > 0) const Divider(height: 1, indent: 18, endIndent: 18, color: AppColors.border),
                      _MatchRow(match: m, onTap: () => _openMatch(m)),
                    ],
                  ],
                ),
              ),
            const SizedBox(height: 16),
            _ViewOn(source: p.source, url: p.url),
            if (leetify) ...[const SizedBox(height: 8), const LeetifyAttribution()],
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.profile});

  final Cs2Profile profile;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final level = p.faceitLevel;
    return TrackerCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Column(
        children: [
          if (p.avatar != null)
            CircleAvatar(radius: 32, backgroundImage: NetworkImage(p.avatar!), backgroundColor: AppColors.surfaceLow)
          else
            const CircleAvatar(radius: 32, backgroundColor: AppColors.surfaceLow, child: Icon(Icons.person_rounded, color: AppColors.textFaint)),
          const SizedBox(height: 10),
          Text(p.name, style: AppText.display(22)),
          if ([p.country?.toUpperCase(), p.region].nonNulls.isNotEmpty)
            Text([p.country?.toUpperCase(), p.region].nonNulls.join(' · '), style: AppText.label(size: 10, color: AppColors.textFaint)),
          const SizedBox(height: 16),
          if (p.premier != null) ...[
            Text('CS RATING · PREMIER', style: AppText.label()),
            const SizedBox(height: 4),
            Text(_number.format(p.premier), style: AppText.display(40, color: premierColor(p.premier!))),
            const SizedBox(height: 14),
          ],
          FactGrid(columns: 2, [
            Fact(
              'FACEIT',
              level == null ? '—' : 'Level $level${p.faceitElo == null ? '' : ' · ${_number.format(p.faceitElo)}'}',
              color: level == null ? AppColors.text : faceitLevelColor(level),
            ),
            if (p.source == Cs2Source.leetify) Fact('Wingman', skillGroup(p.wingman) ?? '—'),
            if (p.winrate != null) Fact('Win rate', '${(p.winrate! * 100).round()}%'),
            if (p.totalMatches != null) Fact('Matches', _number.format(p.totalMatches)),
          ]),
        ],
      ),
    );
  }
}

class _MatchRow extends StatelessWidget {
  const _MatchRow({required this.match, this.onTap});

  final Cs2Match match;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final m = match;
    final color = m.won == null ? AppColors.textDim : (m.won! ? AppColors.gain : AppColors.loss);
    final rank = m.rank == null
        ? null
        : m.kind == 'faceit'
            ? '${_number.format(m.rank)} Elo'
            : m.kind == 'premier'
                ? _number.format(m.rank)
                : skillGroup(m.rank);
    final details = [
      if (m.finishedAt != null) matchDate(m.finishedAt!),
      m.kindLabel,
      if (m.kills != null) '${m.kills}/${m.deaths}/${m.assists}',
    ].join('  ·  ');
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: color.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
              child: Text(m.won == null ? 'T' : (m.won! ? 'W' : 'L'), style: AppText.display(16, color: color)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text((m.map ?? 'Match').toUpperCase(), style: AppText.display(15)),
                  const SizedBox(height: 3),
                  Text(details.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.label(size: 10)),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (m.score != null && m.score!.length == 2) Text('${m.score![0]} – ${m.score![1]}', style: AppText.display(16, color: color)),
                if (rank != null) Text(rank, style: AppText.mono(size: 11)),
              ],
            ),
            if (onTap != null) const Icon(Icons.chevron_right_rounded, color: AppColors.textFaint, size: 20),
          ],
        ),
      ),
    );
  }
}

/// One CS2 match: both teams with every player's K/D/A and damage. Tap a player for their page.
class Cs2MatchPage extends StatefulWidget {
  const Cs2MatchPage({super.key, required this.source, required this.match, this.playerId});

  final Cs2Source source;
  final Cs2Match match;

  /// The player whose page this came from (highlighted, and their team first).
  final String? playerId;

  @override
  State<Cs2MatchPage> createState() => _Cs2MatchPageState();
}

class _Cs2MatchPageState extends State<Cs2MatchPage> {
  Future<Cs2Scoreboard>? _board;
  String? _opening;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _board ??= AppScope.of(context).api.cs2Match(widget.source, widget.match.id);
  }

  Future<void> _openPlayer(Cs2ScoreboardPlayer player) async {
    // Leetify players by Steam64 ID; FACEIT players by nickname.
    final q = widget.source == Cs2Source.leetify ? player.id : player.name;
    if (q == null || _opening != null) return;
    setState(() => _opening = player.name);
    try {
      final profile = await AppScope.of(context).api.cs2Profile(widget.source, q);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => Cs2ProfilePage(profile: profile, query: q)));
    } on TrackerApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _opening = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text((widget.match.map ?? 'Match').toUpperCase(), style: AppText.label(size: 14, color: AppColors.text))),
      body: FutureBuilder<Cs2Scoreboard>(
        future: _board,
        builder: (context, snap) {
          if (snap.hasError) {
            final e = snap.error;
            return Center(child: Text(e is TrackerApiException ? e.message : "Couldn't load this match.", style: const TextStyle(color: AppColors.textDim)));
          }
          final board = snap.data;
          if (board == null) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
          final mine = board.players.where((p) => p.id == widget.playerId).firstOrNull;
          final teams = [...board.teams]..sort((a, b) => (a.id == mine?.team ? 0 : 1) - (b.id == mine?.team ? 0 : 1));
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
            children: [
              if (teams.length == 2)
                TrackerCard(
                  child: Column(
                    children: [
                      Text('${teams[0].rounds ?? '—'} – ${teams[1].rounds ?? '—'}', style: AppText.display(34)),
                      Text([widget.match.kindLabel, ?board.map].join('  ·  ').toUpperCase(), style: AppText.label(size: 10)),
                    ],
                  ),
                ),
              for (final (i, team) in teams.indexed) ...[
                SectionTitle(
                  mine == null ? team.id : (i == 0 ? 'Your Team' : 'Enemy Team'),
                  trailing: team.won == null
                      ? null
                      : Text(team.won! ? 'WON' : 'LOST', style: AppText.label(color: team.won! ? AppColors.gain : AppColors.loss)),
                ),
                TrackerCard(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Material(
                    type: MaterialType.transparency,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                          child: Row(
                            children: [
                              Expanded(child: Text('PLAYER', style: AppText.label(size: 9, color: AppColors.textFaint))),
                              SizedBox(width: 80, child: Text('K / D / A', textAlign: TextAlign.center, style: AppText.label(size: 9, color: AppColors.textFaint))),
                              SizedBox(width: 44, child: Text(board.statLabel, textAlign: TextAlign.right, style: AppText.label(size: 9, color: AppColors.textFaint))),
                            ],
                          ),
                        ),
                        for (final p in board.players.where((p) => p.team == team.id))
                          InkWell(
                            onTap: () => _openPlayer(p),
                            child: Container(
                              color: identical(p, mine) ? cs2Color.withValues(alpha: 0.12) : null,
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                                  ),
                                  if (_opening == p.name)
                                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                                  SizedBox(width: 80, child: Text('${p.kills} / ${p.deaths} / ${p.assists}', textAlign: TextAlign.center, style: AppText.mono(size: 12))),
                                  SizedBox(width: 44, child: Text(p.stat == null ? '—' : '${p.stat}', textAlign: TextAlign.right, style: AppText.display(15))),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _ViewOn(
                source: board.source,
                url: board.source == Cs2Source.leetify
                    ? 'https://leetify.com/app/match-details/${widget.match.id}'
                    : 'https://www.faceit.com/en/cs2/room/${widget.match.id}',
              ),
              if (board.source == Cs2Source.leetify) ...[const SizedBox(height: 8), const LeetifyAttribution()],
            ],
          );
        },
      ),
    );
  }
}

// MARK: - Your CS2 profile on the home screen (same flow and layout as the tracked games)

/// "Link your CS2 profile" on the home screen's CS2 tab (_LinkPrompt in home_page.dart).
class Cs2LinkPrompt extends StatelessWidget {
  const Cs2LinkPrompt({super.key});

  @override
  Widget build(BuildContext context) {
    return TrackerCard(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.gps_fixed_rounded, size: 40, color: cs2Color),
          const SizedBox(height: 14),
          Text('SEE YOUR CS2 RANK', style: AppText.display(22)),
          const SizedBox(height: 8),
          const Text(
            'Link your Steam profile (Premier, through Leetify) or your FACEIT nickname to see your rating, '
            "Elo and recent matches here. CS2 is looked up live each time, so there's no history or widgets.",
            style: TextStyle(color: AppColors.textDim, height: 1.4),
          ),
          const SizedBox(height: 20),
          Cs2Button(
            label: 'Link CS2 account',
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LinkCs2Page())),
          ),
        ],
      ),
    );
  }
}

/// Linking your CS2 profile (LinkAccountPage's layout): Steam link or FACEIT nickname.
class LinkCs2Page extends StatefulWidget {
  const LinkCs2Page({super.key});

  @override
  State<LinkCs2Page> createState() => _LinkCs2PageState();
}

class _LinkCs2PageState extends State<LinkCs2Page> {
  final _query = TextEditingController();
  Cs2Source? _source;
  bool _busy = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _source ??= AppScope.of(context).cs2Link?.source ?? Cs2Source.leetify;
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final source = _source!;
    if (_query.text.trim().isEmpty) {
      setState(() => _error = source == Cs2Source.leetify ? 'Paste your Steam profile link or Steam ID.' : 'Enter your FACEIT nickname.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await AppScope.of(context).linkCs2(source, _query.text);
      if (mounted) Navigator.of(context).pop();
    } on TrackerApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final source = _source ?? Cs2Source.leetify;
    return Scaffold(
      appBar: AppBar(title: const Text('Link CS2')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
        children: [
          Container(
            height: 120,
            decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(20)),
            child: Center(
              child: Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(color: cs2Color.withValues(alpha: 0.16), shape: BoxShape.circle),
                child: const Icon(Icons.gps_fixed_rounded, size: 40, color: cs2Color),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Cs2SourceFields(
            source: source,
            controller: _query,
            onSource: (s) => setState(() {
              _source = s;
              _error = null;
            }),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...[
            const SizedBox(height: 18),
            Text(_error!, style: const TextStyle(color: AppColors.loss, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 28),
          Cs2Button(label: 'Link', busy: _busy, onPressed: _submit),
          const SizedBox(height: 14),
          Text(
            source == Cs2Source.leetify
                ? 'Paste the link to your Steam profile (or your Steam ID). Your Premier rating comes from Leetify, so you need a Leetify account.'
                : 'Your FACEIT nickname, exactly as on FACEIT.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.4),
          ),
          if (source == Cs2Source.leetify) ...[const SizedBox(height: 24), const LeetifyAttribution()],
        ],
      ),
    );
  }
}

/// The matches that headline a profile: Premier (Leetify with a CS Rating) or FACEIT.
String _headlineKind(Cs2Profile p) => p.source == Cs2Source.leetify && p.premier != null ? 'premier' : 'faceit';

/// Today from the recent matches: games, wins and losses, and how far the headline rating moved
/// (its rating after today's last match minus after the last match before today).
({int games, int wins, int losses, int? delta}) cs2Today(Cs2Profile p, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final todays = [
    for (final m in p.matches)
      if (m.finishedAt != null && DateUtils.dateOnly(m.finishedAt!) == today) m,
  ];
  final kind = _headlineKind(p);
  final ranked = [
    for (final m in p.matches)
      if (m.kind == kind && m.rank != null && m.finishedAt != null) m,
  ];
  final latestToday = ranked.where((m) => DateUtils.dateOnly(m.finishedAt!) == today).firstOrNull;
  final beforeToday = ranked.where((m) => m.finishedAt!.isBefore(today)).firstOrNull;
  return (
    games: todays.length,
    wins: todays.where((m) => m.won == true).length,
    losses: todays.where((m) => m.won == false).length,
    // No ranked games today: 0. Today's games but nothing to compare with: unknown.
    delta: latestToday == null ? 0 : (beforeToday == null ? null : latestToday.rank! - beforeToday.rank!),
  );
}

/// Your CS2 tab on the home screen: the same cards, in the same order, as the tracked games.
class Cs2Dashboard extends StatelessWidget {
  const Cs2Dashboard({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final p = state.cs2Profile;
    if (p == null) {
      return TrackerCard(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: state.cs2Error != null
              ? Text(state.cs2Error!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textDim))
              : const CircularProgressIndicator(strokeWidth: 2, color: cs2Color),
        ),
      );
    }
    final leetify = p.source == Cs2Source.leetify;
    final maps = Cs2MapStat.from(p.matches);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (state.cs2Error != null) ...[
          Text(state.cs2Error!, style: const TextStyle(color: AppColors.loss, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
        ],
        Cs2PlayerCard(profile: p, name: state.cs2Link?.name ?? p.name),
        if (p.matches.isNotEmpty) ...[
          const SizedBox(height: 12),
          Cs2SessionsCard(profile: p, player: state.cs2Link?.name ?? p.name),
        ],
        if (leetify && (p.aim != null || p.positioning != null || p.utility != null)) ...[
          const SectionTitle('Leetify ratings'),
          Cs2RatingsCard(profile: p),
        ],
        SectionTitle(p.matches.isEmpty ? 'Recent Matches' : 'Recent Matches · ${p.matches.length}'),
        Cs2MatchList(profile: p),
        if (maps.isNotEmpty) ...[
          const SectionTitle('By Map'),
          Cs2MapCard(maps: maps),
        ],
        if (p.competitive.isNotEmpty) ...[
          const SectionTitle('Competitive'),
          Cs2CompetitiveCard(profile: p),
        ],
        const SizedBox(height: 16),
        _ViewOn(source: p.source, url: p.url),
        if (leetify) ...[const SizedBox(height: 8), const LeetifyAttribution()],
      ],
    );
  }
}

/// The rank card (RankHero's layout): badge, rating, today's three stats and tags.
class Cs2PlayerCard extends StatelessWidget {
  const Cs2PlayerCard({super.key, required this.profile, required this.name, this.now});

  final Cs2Profile profile;
  final String name;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    final premier = _headlineKind(p) == 'premier';
    final value = premier ? p.premier : p.faceitElo;
    final color = premier ? premierColor(p.premier!) : (p.faceitLevel == null ? AppColors.text : faceitLevelColor(p.faceitLevel!));
    final today = cs2Today(p, now: now);
    final tags = [
      if (premier && p.faceitLevel != null) 'FACEIT level ${p.faceitLevel}${p.faceitElo == null ? '' : ' · ${_number.format(p.faceitElo)} Elo'}',
      if (skillGroup(p.wingman) case final w?) 'Wingman $w',
      ?p.region,
      if (p.totalMatches != null) '${_number.format(p.totalMatches)} matches',
    ];
    return TrackerCard(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: Text(name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500, color: AppColors.textDim)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: AppColors.surfaceLow, borderRadius: BorderRadius.circular(99)),
                child: Text(p.source.label.toUpperCase(), style: AppText.label(color: AppColors.textFaint, size: 10)),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(color: AppColors.surfaceLow, shape: BoxShape.circle),
            child: p.avatar != null
                ? CircleAvatar(radius: 42, backgroundImage: NetworkImage(p.avatar!), backgroundColor: AppColors.surface)
                : SizedBox(width: 84, height: 84, child: Icon(Icons.gps_fixed_rounded, size: 48, color: color)),
          ),
          const SizedBox(height: 14),
          Text(premier ? 'CS RATING · PREMIER' : 'FACEIT ELO', style: AppText.label()),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value == null ? 'UNRANKED' : _number.format(value), style: AppText.display(30, color: color)),
          ),
          const SizedBox(height: 4),
          Text(premier ? 'Premier' : (p.faceitLevel == null ? 'FACEIT' : 'Level ${p.faceitLevel}'), style: AppText.mono(size: 15)),
          const SizedBox(height: 18),
          Row(
            children: [
              _Cs2Stat(
                label: 'Today',
                value: today.delta == null ? '—' : signed(today.delta!),
                color: today.delta == null ? AppColors.text : AppColors.delta(today.delta!),
              ),
              _Cs2Stat(label: 'Games', value: '${today.games}'),
              _Cs2Stat(
                label: 'W / L',
                span: TextSpan(children: [
                  TextSpan(text: '${today.wins}', style: const TextStyle(color: AppColors.gain)),
                  const TextSpan(text: ' / ', style: TextStyle(color: AppColors.textFaint)),
                  TextSpan(text: '${today.losses}', style: const TextStyle(color: AppColors.loss)),
                ]),
              ),
            ],
          ),
          if (tags.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(tags.join('  ·  ').toUpperCase(), textAlign: TextAlign.center, style: AppText.label(color: AppColors.textFaint, size: 10)),
          ],
        ],
      ),
    );
  }
}

/// One of the three stat blocks (the rank card's _Stat).
class _Cs2Stat extends StatelessWidget {
  const _Cs2Stat({required this.label, this.value, this.span, this.color = AppColors.text});

  final String label;
  final String? value;
  final TextSpan? span;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4),
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(color: AppColors.surfaceLow, borderRadius: BorderRadius.circular(14)),
        child: Column(
          children: [
            FittedBox(fit: BoxFit.scaleDown, child: Text.rich(span ?? TextSpan(text: value), style: AppText.display(18, color: color))),
            const SizedBox(height: 3),
            Text(label.toUpperCase(), style: AppText.label(size: 9, color: AppColors.textFaint)),
          ],
        ),
      ),
    );
  }
}

/// Leetify's Aim / Positioning / Utility, named and shown as Leetify does.
class Cs2RatingsCard extends StatelessWidget {
  const Cs2RatingsCard({super.key, required this.profile});

  final Cs2Profile profile;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    return TrackerCard(
      child: FactGrid(columns: 3, [
        Fact('Aim', p.aim == null ? '—' : '${p.aim!.round()}'),
        Fact('Positioning', p.positioning == null ? '—' : '${p.positioning!.round()}'),
        Fact('Utility', p.utility == null ? '—' : '${p.utility!.round()}'),
      ]),
    );
  }
}

/// Recent matches like the games' match list: five rows, the rest scroll inside the card.
class Cs2MatchList extends StatelessWidget {
  const Cs2MatchList({super.key, required this.profile});

  final Cs2Profile profile;

  static const _rowHeight = 64.0;

  @override
  Widget build(BuildContext context) {
    final p = profile;
    if (p.matches.isEmpty) {
      return const TrackerCard(child: Text('No recent matches.', style: TextStyle(color: AppColors.textDim)));
    }
    void open(Cs2Match m) => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => Cs2MatchPage(source: p.source, match: m, playerId: p.source == Cs2Source.leetify ? p.steam64 : p.id),
        ));
    return TrackerCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        height: _rowHeight * (p.matches.length < 5 ? p.matches.length : 5),
        child: Scrollbar(
          child: ListView.separated(
            padding: EdgeInsets.zero,
            physics: const ClampingScrollPhysics(),
            itemCount: p.matches.length,
            separatorBuilder: (_, _) => const Divider(height: 1, indent: 18, endIndent: 18, color: AppColors.border),
            itemBuilder: (context, i) => SizedBox(height: _rowHeight - 1, child: _MatchRow(match: p.matches[i], onTap: () => open(p.matches[i]))),
          ),
        ),
      ),
    );
  }
}

/// Games and wins per map, from the recent matches.
class Cs2MapStat {
  const Cs2MapStat(this.map, this.games, this.wins);

  final String map;
  final int games;
  final int wins;

  static List<Cs2MapStat> from(List<Cs2Match> matches) {
    final games = <String, int>{};
    final wins = <String, int>{};
    for (final m in matches) {
      if (m.map == null) continue;
      games[m.map!] = (games[m.map!] ?? 0) + 1;
      if (m.won == true) wins[m.map!] = (wins[m.map!] ?? 0) + 1;
    }
    return [for (final e in games.entries) Cs2MapStat(e.key, e.value, wins[e.key] ?? 0)]
      ..sort((a, b) => b.games != a.games ? b.games.compareTo(a.games) : b.wins.compareTo(a.wins));
  }
}

/// By Map (MapStatsCard's look): games and win rate per map over the recent matches.
class Cs2MapCard extends StatelessWidget {
  const Cs2MapCard({super.key, required this.maps});

  final List<Cs2MapStat> maps;

  @override
  Widget build(BuildContext context) {
    return TrackerCard(
      child: Column(
        children: [
          for (final (i, m) in maps.indexed) ...[
            if (i > 0) const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(m.map.toUpperCase(), style: AppText.display(15)),
                      const SizedBox(height: 3),
                      Text('${m.games} ${m.games == 1 ? 'GAME' : 'GAMES'}', style: AppText.label(size: 10)),
                    ],
                  ),
                ),
                Text(
                  '${(m.wins * 100 / m.games).round()}% WINS',
                  style: AppText.display(15, color: m.wins * 2 >= m.games ? AppColors.gain : AppColors.loss),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Competitive skill group per map.
class Cs2CompetitiveCard extends StatelessWidget {
  const Cs2CompetitiveCard({super.key, required this.profile});

  final Cs2Profile profile;

  @override
  Widget build(BuildContext context) {
    return TrackerCard(
      child: Column(
        children: [
          for (final (i, c) in profile.competitive.indexed) ...[
            if (i > 0) const Divider(height: 18, color: AppColors.border),
            Row(
              children: [
                Expanded(child: Text(c.map.toUpperCase(), style: AppText.display(14))),
                Text(skillGroup(c.rank) ?? '${c.rank}', style: AppText.label(size: 11, color: AppColors.text)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// The rows for you vs another CS2 profile from the same source.
List<CompareRow> cs2CompareRows(Cs2Profile me, Cs2Profile them) {
  String n(num? v) => v == null ? '—' : _number.format(v);
  String r(double? v) => v == null ? '—' : '${v.round()}';
  Iterable<Cs2Match> last10(Cs2Profile p) => p.matches.take(10).where((m) => m.won != null);
  int? wins(Cs2Profile p) => last10(p).isEmpty ? null : last10(p).where((m) => m.won!).length;
  String winsText(Cs2Profile p) => last10(p).isEmpty ? '—' : '${wins(p)}/${last10(p).length}';
  final leetify = me.source == Cs2Source.leetify;
  return [
    if (leetify) CompareRow('CS Rating', n(me.premier), n(them.premier), mine: me.premier, theirs: them.premier),
    CompareRow('FACEIT Elo', n(me.faceitElo), n(them.faceitElo), mine: me.faceitElo, theirs: them.faceitElo),
    CompareRow('FACEIT level', n(me.faceitLevel), n(them.faceitLevel), mine: me.faceitLevel, theirs: them.faceitLevel),
    if (leetify) ...[
      CompareRow('Wingman', skillGroup(me.wingman) ?? '—', skillGroup(them.wingman) ?? '—', mine: me.wingman, theirs: them.wingman),
      CompareRow('Aim', r(me.aim), r(them.aim), mine: me.aim, theirs: them.aim),
      CompareRow('Positioning', r(me.positioning), r(them.positioning), mine: me.positioning, theirs: them.positioning),
      CompareRow('Utility', r(me.utility), r(them.utility), mine: me.utility, theirs: them.utility),
    ],
    CompareRow('Wins · last 10', winsText(me), winsText(them), mine: wins(me), theirs: wins(them)),
  ];
}

/// Head to head (ComparePage's layout) between your CS2 profile and another one.
class Cs2ComparePage extends StatelessWidget {
  const Cs2ComparePage({super.key, required this.me, required this.them});

  final Cs2Profile me;
  final Cs2Profile them;

  @override
  Widget build(BuildContext context) {
    final rows = cs2CompareRows(me, them);
    final mine = rows.where((r) => r.winner == 1).length;
    final theirs = rows.where((r) => r.winner == -1).length;
    Widget side(Cs2Profile p, String label) => Column(
          children: [
            const Icon(Icons.gps_fixed_rounded, color: cs2Color, size: 32),
            const SizedBox(height: 8),
            Text(label.toUpperCase(), style: AppText.label(size: 9, color: AppColors.textFaint)),
            const SizedBox(height: 2),
            Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
          ],
        );
    return Scaffold(
      appBar: AppBar(title: Text('HEAD TO HEAD', style: AppText.label(size: 14, color: AppColors.text))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 40),
        children: [
          TrackerCard(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: side(me, 'You')),
                    Text('$mine – $theirs', style: AppText.display(30)),
                    Expanded(child: side(them, 'Them')),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  (mine == theirs ? 'Dead even' : mine > theirs ? 'You lead' : '${them.name} leads').toUpperCase(),
                  style: AppText.label(color: mine == theirs ? AppColors.textDim : mine > theirs ? AppColors.gain : AppColors.loss),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          TrackerCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: [
                for (final (i, row) in rows.indexed) ...[
                  if (i > 0) const Divider(height: 1, indent: 16, endIndent: 16, color: AppColors.border),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      children: [
                        Expanded(child: Text(row.myText, style: AppText.display(16, color: row.winner == 1 ? AppColors.gain : AppColors.text))),
                        Expanded(flex: 2, child: Text(row.label.toUpperCase(), textAlign: TextAlign.center, style: AppText.label(size: 10))),
                        Expanded(
                          child: Text(
                            row.theirText,
                            textAlign: TextAlign.right,
                            style: AppText.display(16, color: row.winner == -1 ? AppColors.gain : AppColors.text),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (me.source == Cs2Source.leetify) ...[const SizedBox(height: 20), const LeetifyAttribution()],
        ],
      ),
    );
  }
}


/// Every CS2 session in the recent matches, newest first: swipe (or tap the arrows) to go back
/// (SessionsCard in insight_cards.dart).
class Cs2SessionsCard extends StatefulWidget {
  const Cs2SessionsCard({super.key, required this.profile, required this.player, this.now});

  final Cs2Profile profile;
  final String player;
  final DateTime? now;

  @override
  State<Cs2SessionsCard> createState() => _Cs2SessionsCardState();
}

class _Cs2SessionsCardState extends State<Cs2SessionsCard> {
  int _index = 0;
  bool _back = true;

  List<Cs2Session> get _sessions => cs2Sessions(widget.profile.matches, kind: _headlineKind(widget.profile));

  void _go(int index, int count) {
    if (index < 0 || index >= count) return;
    setState(() {
      _back = index > _index;
      _index = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    final sessions = _sessions;
    if (sessions.isEmpty) return const SizedBox.shrink();
    final count = sessions.length;
    final i = _index.clamp(0, count - 1);
    final card = Cs2SessionCard(
      key: ValueKey(sessions[i].start),
      profile: widget.profile,
      session: sessions[i],
      player: widget.player,
      now: widget.now,
      title: i == 0 ? null : 'Earlier session',
    );
    return Column(
      children: [
        GestureDetector(
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v < -200) _go(i + 1, count);
            if (v > 200) _go(i - 1, count);
          },
          child: AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (child, animation) {
                final dx = (_back ? 1.0 : -1.0) * (child.key == card.key ? 0.25 : -0.25);
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(position: Tween(begin: Offset(dx, 0), end: Offset.zero).animate(animation), child: child),
                );
              },
              layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
              child: card,
            ),
          ),
        ),
        if (count > 1)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Newer session',
                  visualDensity: VisualDensity.compact,
                  onPressed: i > 0 ? () => _go(i - 1, count) : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                  color: AppColors.textDim,
                ),
                Text('${i + 1} / $count', style: AppText.label(size: 10, color: AppColors.textFaint)),
                IconButton(
                  tooltip: 'Older session',
                  visualDensity: VisualDensity.compact,
                  onPressed: i < count - 1 ? () => _go(i + 1, count) : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                  color: AppColors.textDim,
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One CS2 session (SessionCard's layout): rating change, games, W/L, best and worst, shareable.
class Cs2SessionCard extends StatelessWidget {
  const Cs2SessionCard({super.key, required this.profile, required this.session, required this.player, this.now, this.title});

  final Cs2Profile profile;
  final Cs2Session session;
  final String player;
  final DateTime? now;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final premier = _headlineKind(profile) == 'premier';
    final over = s.isOver(now ?? DateTime.now());
    final minutes = s.end.difference(s.start).inMinutes;
    final when = '${matchDate(s.start, now: now)} – ${DateFormat.Hm().format(s.end)}';
    final net = s.net;
    final end = s.endRating;
    final start = s.startRating;
    final leetify = profile.source == Cs2Source.leetify;
    return ShareableCard(
      fileName: 'phamitracker-cs2-session',
      child: TrackerCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: 36),
              child: Row(
                children: [
                  const Icon(Icons.gps_fixed_rounded, size: 14, color: cs2Color),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text((title ?? (over ? 'Last session' : 'Current session')).toUpperCase(), overflow: TextOverflow.ellipsis, style: AppText.label()),
                  ),
                  Text('  ·  $player', overflow: TextOverflow.ellipsis, style: AppText.label(color: AppColors.textFaint)),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // The rating change when there is one, otherwise the result.
                if (net != null)
                  Text('${signed(net)} ${premier ? '' : 'Elo'}'.trim(), style: AppText.display(34, color: AppColors.delta(net)))
                else
                  Text('${s.wins}W ${s.losses}L', style: AppText.display(34, color: s.wins >= s.losses ? AppColors.gain : AppColors.loss)),
                const Spacer(),
                if (end != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        premier ? 'PREMIER' : 'FACEIT',
                        style: AppText.display(14, color: premier ? premierColor(end) : AppColors.text),
                      ),
                      Text(start == null ? _number.format(end) : '${_number.format(start)} → ${_number.format(end)}', style: AppText.mono(size: 12)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '$when  ·  ${minutes < 60 ? '$minutes min' : '${minutes ~/ 60}h ${minutes % 60}m'}'.toUpperCase(),
              style: AppText.label(size: 10, color: AppColors.textFaint),
            ),
            const SizedBox(height: 14),
            FactGrid(columns: 4, [
              Fact('Games', '${s.matches.length}'),
              Fact('W / L', '${s.wins}/${s.losses}'),
              if (s.best != null) ...[
                Fact('Best', signed(s.best!), color: AppColors.delta(s.best!)),
                Fact('Worst', signed(s.worst!), color: AppColors.delta(s.worst!)),
              ] else ...[
                Fact('Kills', s.kills == null ? '—' : '${s.kills}'),
                Fact('K/D', s.kills == null || (s.deaths ?? 0) == 0 ? '—' : (s.kills! / s.deaths!).toStringAsFixed(2)),
              ],
            ]),
            // Leetify's data in a shared image keeps its badge.
            if (leetify) ...[
              const SizedBox(height: 12),
              const Align(alignment: Alignment.centerLeft, child: LeetifyAttribution(height: 24, linked: false)),
            ],
          ],
        ),
      ),
    );
  }
}
