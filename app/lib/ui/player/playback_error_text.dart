import '../../domain/episode_player.dart';
import '../../l10n/generated/app_localizations.dart';

/// The message for [PlaybackState.error]: a connection that never answered
/// says so, any other failure uses the generic one.
String playbackErrorText(AppLocalizations l10n, Object error) =>
    error is AudioStartTimeout ? l10n.playerConnectError : l10n.playerError;
