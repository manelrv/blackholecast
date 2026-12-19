import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';

/// Distinguishes connection failures from other playback errors.
String playbackErrorText(AppLocalizations l10n, Object error) =>
    switch (error) {
      AudioStartTimeout() => l10n.playerConnectError,
      AudioConnectionLost() => l10n.playerConnectionLost,
      // Nothing was loaded: the generic message, a retry loads it.
      LocalFileUnavailable() => l10n.playerError,
      _ => l10n.playerError,
    };
