/// Pure mapping from just_audio values to [PlaybackState]; no audio here.
library;

import 'package:just_audio/just_audio.dart';

import '../../domain/episode_player.dart';
import '../../domain/recent_errors.dart';

/// [state] updated from the player's `playing` flag and processing state.
PlaybackState applyProcessing(
  PlaybackState state, {
  required bool playing,
  required ProcessingState processing,
}) {
  final completed = processing == ProcessingState.completed;
  return state.copyWith(
    playing: playing && !completed,
    completed: completed,
    loading:
        processing == ProcessingState.loading ||
        processing == ProcessingState.buffering,
  );
}

/// The reported duration wins; the feed's one stands in until then.
Duration? resolveDuration(Duration? fromFeed, Duration? reported) =>
    reported ?? fromFeed;

/// A readable cause for a load or playback failure.
Object errorFrom(Object error) =>
    error is PlayerException ? (error.message ?? error.toString()) : '$error';

/// The type name and short code recorded for [error] in the recent errors
/// (S15): `PlayerException` with its numeric code, any other error by type
/// name. Never the message, which can hold a URL or a path.
({String kind, String? code}) errorKindAndCode(Object error) =>
    error is PlayerException
    ? (kind: 'PlayerException', code: '${error.code}')
    : (kind: errorKind(error), code: null);
