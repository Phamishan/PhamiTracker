import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/cs2.dart';
import '../models/game.dart';
import '../services/changelog_service.dart';
import '../theme/app_theme.dart';
import '../widgets/changelog_dialog.dart';
import '../widgets/common.dart';
import '../widgets/game_logo.dart';
import 'link_account_page.dart';
import 'cs2_page.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Settings', style: AppText.display(24, weight: FontWeight.w500)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 40),
        children: [
          const SectionTitle('Accounts'),
          for (final game in Game.values) ...[_AccountTile(game: game), const SizedBox(height: 10)],
          const _Cs2AccountTile(),
          const SizedBox(height: 10),
          if (defaultTargetPlatform == TargetPlatform.iOS) ...[
            const SectionTitle('Live Activity'),
            const _LiveActivityTile(),
            const SectionTitle('Notifications'),
            const _NotificationsTile(),
          ],
          const SectionTitle('Widgets'),
          const TrackerCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Bullet(Icons.bolt_rounded, 'RP Today', 'Points, games and W/L today.'),
                SizedBox(height: 14),
                _Bullet(Icons.sports_esports_rounded, 'Last Session', 'Your latest session at a glance.'),
                SizedBox(height: 14),
                _Bullet(Icons.flag_rounded, 'Rank Goal', 'Your goal and how far away it is.'),
                SizedBox(height: 14),
                _Bullet(Icons.show_chart_rounded, 'Climb', 'Your climb, from 7 days to all time.'),
                SizedBox(height: 14),
                _Bullet(Icons.map_rounded, 'Map Rotation', 'The Apex map now, with a countdown.'),
                SizedBox(height: 14),
                _Bullet(
                  Icons.touch_app_rounded,
                  'Customise',
                  'Long-press → Edit Widget to pick Apex, VALORANT or LOL. Lock screen sizes too.',
                ),
              ],
            ),
          ),
          const SectionTitle('About'),
          FutureBuilder(
            future: ChangelogService.load(),
            builder: (context, snapshot) => _SettingsTile(
              icon: Icons.info_rounded,
              title: 'About PhamiTracker',
              subtitle: snapshot.data?.isNotEmpty == true ? 'Version ${snapshot.data!.first.version}' : 'Version history',
              onTap: () => showChangelogDialog(context),
            ),
          ),
          const SizedBox(height: 18),
          const Text(
            "Data from apexlegendsapi.com, HenrikDev, Riot Games and FACEIT. CS2 Premier: Data Provided by Leetify. "
            "Not endorsed by EA, Respawn, Riot Games, Valve, Leetify or FACEIT.",
            textAlign: TextAlign.center,
            style: TextStyle(color: AppColors.textFaint, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// Filled row with an icon, title and subtitle (same shape as PhamiJam's settings tiles).
class _SettingsTile extends StatelessWidget {
  const _SettingsTile({required this.icon, required this.title, required this.subtitle, this.onTap});

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Icon(icon, color: AppColors.text, size: 22),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                    const SizedBox(height: 2),
                    Text(subtitle, style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: AppColors.textFaint),
            ],
          ),
        ),
      ),
    );
  }
}

/// Your CS2 profile (_AccountTile's layout). Only the link is saved; nothing is tracked.
class _Cs2AccountTile extends StatelessWidget {
  const _Cs2AccountTile();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final link = state.cs2Link;
    return TrackerCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: cs2Color.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: const Center(child: Cs2Logo(size: 22, color: cs2Color)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('CS2', style: TextStyle(fontWeight: FontWeight.w900)),
                Text(
                  link == null ? 'Not linked' : [link.name, ...?state.cs2Player?.sources.map((s) => s.label)].join(' · '),
                  style: const TextStyle(color: AppColors.textDim, fontSize: 13),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LinkCs2Page())),
            child: Text(
              link == null ? 'Link' : 'Change',
              style: const TextStyle(color: cs2Color, fontWeight: FontWeight.w800),
            ),
          ),
          if (link != null)
            IconButton(
              tooltip: 'Unlink',
              icon: const Icon(Icons.link_off_rounded, color: AppColors.textDim),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: const Text('Unlink CS2?'),
                    content: const Text('Your CS2 profile is removed from the home screen. Nothing else was stored.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Unlink', style: TextStyle(color: AppColors.loss)),
                      ),
                    ],
                  ),
                );
                if (ok == true) await state.unlinkCs2();
              },
            ),
        ],
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({required this.game});

  final Game game;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final account = state.accounts[game];
    final subtitle = account == null
        ? 'Not linked'
        : [
            account.displayName,
            game.regions?[account.region] ?? game.platforms[account.platform],
            if (game == Game.lol) game.platforms[account.platform],
          ].nonNulls.join(' · ');

    return TrackerCard(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: game.glow.withValues(alpha: 0.16), shape: BoxShape.circle),
            child: Center(child: GameLogo(game, size: 22, color: game.glow)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(game.title, style: const TextStyle(fontWeight: FontWeight.w900)),
                Text(subtitle, style: const TextStyle(color: AppColors.textDim, fontSize: 13)),
              ],
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => LinkAccountPage(game: game))),
            child: Text(
              account == null ? 'Link' : 'Change',
              style: TextStyle(color: game.glow, fontWeight: FontWeight.w800),
            ),
          ),
          if (account != null)
            IconButton(
              tooltip: 'Unlink',
              icon: const Icon(Icons.link_off_rounded, color: AppColors.textDim),
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (context) => AlertDialog(
                    title: Text('Unlink ${game.title}?'),
                    content: const Text('Tracking stops and your recorded matches for this account are deleted.'),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
                      TextButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Unlink', style: TextStyle(color: AppColors.loss)),
                      ),
                    ],
                  ),
                );
                if (ok == true) await state.unlink(game);
              },
            ),
        ],
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.icon, this.title, this.body);

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: AppColors.textFaint),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text(body, style: const TextStyle(color: AppColors.textDim, height: 1.35)),
            ],
          ),
        ),
      ],
    );
  }
}

/// Automatic Live Activity: on the lock screen and in the Dynamic Island while you play, started
/// and ended by the worker so you never have to open the app first.
class _LiveActivityTile extends StatelessWidget {
  const _LiveActivityTile();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final on = state.liveActivityEnabled;
    return TrackerCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.phone_iphone_rounded, color: on ? AppColors.accent : AppColors.textFaint),
              const SizedBox(width: 14),
              const Expanded(
                child: Text('Show sessions automatically', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              Switch(
                value: on,
                activeThumbColor: AppColors.accent,
                onChanged: (value) async {
                  final ok = await state.setLiveActivityEnabled(value);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Needs iOS 17.2 or newer, with Live Activities allowed for PhamiTracker in iOS Settings.'),
                      ),
                    );
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              'Your session on the lock screen and Dynamic Island. Starts by itself when you play Apex, VALORANT or LOL.',
              style: const TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }
}

/// Push notifications about favourite players: rank changes, streaks and session recaps.
class _NotificationsTile extends StatelessWidget {
  const _NotificationsTile();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final on = state.notificationsEnabled;
    final count = state.favorites.length;
    return TrackerCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.notifications_rounded, color: on ? AppColors.accent : AppColors.textFaint),
              const SizedBox(width: 14),
              const Expanded(
                child: Text('Goals & favourites', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
              Switch(
                value: on,
                activeThumbColor: AppColors.accent,
                onChanged: (value) async {
                  final ok = await state.setNotificationsEnabled(value);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(const SnackBar(content: Text('Allow notifications for PhamiTracker in iOS Settings first.')));
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(
              'Your goal, your Wrapped, and rank ups, streaks and sessions of favourites. Tap one to open it. '
              '${count == 0 ? 'You have no favourites yet.' : 'Following $count ${count == 1 ? 'player' : 'players'}.'}',
              style: const TextStyle(color: AppColors.textDim, fontSize: 13, height: 1.4),
            ),
          ),
          // Favourites the worker couldn't look up, so they get no notifications.
          if (state.notificationsEnabled && state.missingFavorites.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8, right: 8),
              child: Text(
                "Couldn't find ${state.missingFavorites.map((q) => q.label).join(', ')}. Check the name or platform, then favourite them again.",
                style: const TextStyle(color: AppColors.loss, fontSize: 13, height: 1.4),
              ),
            ),
        ],
      ),
    );
  }
}
