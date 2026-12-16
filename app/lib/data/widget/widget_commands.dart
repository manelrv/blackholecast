/// The buttons of the iOS widgets (iOS 17+): play/pause and skip forward.
///
/// An App Intent in the app process (`ios/Runner/WidgetCommandBridge.swift`)
/// sends the command over the `blackholecast/widget_commands` method channel;
/// [WidgetCommandRunner] does what the player's own buttons do.
library;

import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';

import '../../domain/episode_player.dart';

/// What a widget button asks for. The [id] is stable: it is what the Swift
/// intent sends.
enum WidgetCommand {
  togglePlayPause('toggle'),
  skipForward('skip_forward');

  const WidgetCommand(this.id);

  final String id;

  /// The command with [id], or null when it is not one of ours.
  static WidgetCommand? fromId(Object? id) {
    for (final command in values) {
      if (command.id == id) return command;
    }
    return null;
  }
}

/// A command that waited longer than this for the app (the intent ran while
/// Dart was not up) is dropped: pressing play and having it start minutes
/// later, when the app is opened, would be a surprise.
const widgetCommandMaxAge = Duration(seconds: 30);

/// The platform side of the widget buttons.
abstract interface class WidgetCommandSource {
  /// [onCommand] completes when the command is done and its effect has been
  /// published to the widget: the native side answers the intent only then,
  /// so the reload WidgetKit does after an intent already sees the new state.
  void listen(Future<void> Function(WidgetCommand command) onCommand);
}

/// [WidgetCommandSource] over the `blackholecast/widget_commands` channel.
///
/// Warm: Swift calls `run(id)` while Dart listens. Cold: Swift keeps
/// `{id, at}` entries (`at` in epoch milliseconds) of intents that ran before
/// Dart was ready; [listen] collects them once with `takePending` (those
/// older than [widgetCommandMaxAge] are dropped). Unknown ids are ignored.
class MethodChannelWidgetCommandSource implements WidgetCommandSource {
  MethodChannelWidgetCommandSource({
    MethodChannel? channel,
    DateTime Function()? now,
  }) : _channel =
           channel ?? const MethodChannel('blackholecast/widget_commands'),
       _now = now ?? DateTime.now;

  final MethodChannel _channel;
  final DateTime Function() _now;

  @override
  void listen(Future<void> Function(WidgetCommand command) onCommand) {
    Future<void> deliver(Object? id) async {
      final command = WidgetCommand.fromId(id);
      if (command != null) await onCommand(command);
    }

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'run') await deliver(call.arguments);
    });
    unawaited(_takePending(deliver));
  }

  Future<void> _takePending(Future<void> Function(Object?) deliver) async {
    try {
      final entries = await _channel.invokeListMethod<Object?>('takePending');
      for (final entry in entries ?? const <Object?>[]) {
        if (entry is! Map) continue;
        final at = entry['at'];
        if (at is! int) continue;
        final age = _now().difference(DateTime.fromMillisecondsSinceEpoch(at));
        if (age > widgetCommandMaxAge) continue;
        await deliver(entry['id']);
      }
    } on MissingPluginException {
      // No native side (tests, other platforms).
    } on PlatformException {
      // Nothing pending we can read.
    }
  }
}

/// Runs the widget buttons on the player.
class WidgetCommandRunner {
  WidgetCommandRunner({
    required this.player,
    required this.skipForward,
    required this.resumeLast,
  });

  final EpisodePlayer player;

  /// Skips by the user's skip-forward seconds (the audio handler's
  /// fast-forward).
  final Future<void> Function() skipForward;

  /// Starts the most recent started episode: what play does when the app was
  /// relaunched and nothing is loaded. Returns whether it started one.
  final Future<bool> Function() resumeLast;

  /// How long [run] waits for the player to show the effect of a command.
  static const effectTimeout = Duration(milliseconds: 2000);

  /// Runs [command] and returns once the player's state shows its effect
  /// (playing flipped, an episode loaded, or a seek done), at once when the
  /// command does nothing (no episode to resume or skip), or after
  /// [effectTimeout]: the native intent is answered only then, so the widget
  /// reload that follows an intent sees the resulting state.
  Future<void> run(WidgetCommand command) async {
    try {
      final state = player.state;
      switch (command) {
        case WidgetCommand.togglePlayPause:
          final effect = _effect(command, state);
          if (state.episode == null) {
            // Nothing to resume: nothing will change, so answer now.
            if (!await resumeLast()) return;
          } else if (state.playing) {
            await player.pause();
          } else {
            await player.resume();
          }
          await effect;
        case WidgetCommand.skipForward:
          // A station has nothing to skip in (the widget hides the button; an
          // iOS intent can still arrive from an old widget).
          if (state.episode == null || state.live) return;
          final effect = _effect(command, state);
          await skipForward();
          await effect;
      }
    } catch (e) {
      // A system button must not throw.
      debugPrint('Widget command failed (${e.runtimeType}).');
    }
  }

  /// Completes when the state after [command] differs from [before] the way
  /// the command makes it differ (or never, for a command that does nothing:
  /// the caller bounds the wait).
  Future<void> _effect(WidgetCommand command, PlaybackState before) {
    bool done(PlaybackState s) => switch (command) {
      WidgetCommand.togglePlayPause =>
        before.episode == null
            ? s.episode != null
            : s.playing != before.playing,
      // Only the seek marker: ordinary playback also moves the position.
      WidgetCommand.skipForward => s.seekCount != before.seekCount,
    };
    final completer = Completer<void>();
    late final StreamSubscription<PlaybackState> sub;
    sub = player.states.listen((s) {
      if (!completer.isCompleted && done(s)) completer.complete();
    });
    return completer.future
        .timeout(effectTimeout, onTimeout: () {})
        .whenComplete(sub.cancel);
  }
}
