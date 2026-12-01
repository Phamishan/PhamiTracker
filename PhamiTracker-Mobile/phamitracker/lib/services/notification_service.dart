import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/game.dart';
import '../models/player_query.dart';

/// Where a tapped notification leads (the worker's `open` field).
class NotificationTarget {
  const NotificationTarget.home(this.game) : kind = 'home', player = null;
  const NotificationTarget.wrapped(this.game) : kind = 'wrapped', player = null;
  NotificationTarget.player(PlayerQuery this.player) : kind = 'player', game = player.game;

  /// home: the game's tab; wrapped: its Wrapped; player: a favourite's profile.
  final String kind;
  final Game? game;
  final PlayerQuery? player;

  static NotificationTarget? tryParse(Map<String, dynamic> json) {
    final game = json['game'] is String ? Game.fromId(json['game'] as String) : null;
    switch (json['open']) {
      case 'home' when game != null:
        return NotificationTarget.home(game);
      case 'wrapped' when game != null:
        return NotificationTarget.wrapped(game);
      case 'player' when json['player'] is Map:
        try {
          return NotificationTarget.player(PlayerQuery.fromJson(Map<String, dynamic>.from(json['player'] as Map)));
        } catch (_) {
          return null;
        }
    }
    return null;
  }
}

/// Push notifications: rank changes, streaks and session recaps about favourites, your goal, and
/// "your Wrapped is ready". The worker sends them; this asks iOS for permission and the push
/// token, and hands over the ones that get tapped.
class NotificationService {
  static const _channel = MethodChannel('phamitracker/notifications');

  bool get supported => defaultTargetPlatform == TargetPlatform.iOS && !kIsWeb;

  /// Asks for permission (iOS only prompts the first time) and returns the push token, or null
  /// if notifications aren't allowed.
  Future<String?> requestToken() async {
    if (!supported) return null;
    try {
      return await _channel.invokeMethod<String>('requestToken');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// Calls [onOpen] for every tapped notification, including the one that launched the app.
  void listen(ValueChanged<NotificationTarget> onOpen) {
    if (!supported) return;
    void handle(Object? arguments) {
      if (arguments is! Map) return;
      // Platform maps are Map<Object?, Object?>, nested ones too.
      final json = jsonDecode(jsonEncode(arguments)) as Map<String, dynamic>;
      if (NotificationTarget.tryParse(json) case final target?) onOpen(target);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'opened') handle(call.arguments);
      return null;
    });
    _channel.invokeMethod<Object?>('takeOpened').then(handle, onError: (Object _) {});
  }
}
