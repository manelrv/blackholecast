import '../../l10n/generated/app_localizations.dart';

/// The place to get the app, in the UI language (S7): the landing page.
String shareLandingUrl(AppLocalizations l10n) => switch (l10n.localeName) {
  'es' => 'https://blackholecast.com/es/',
  'ca' => 'https://blackholecast.com/ca/',
  _ => 'https://blackholecast.com/',
};

/// A position as `m:ss`, or `h:mm:ss` from one hour (whole seconds).
String shareTimeLabel(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  final ss = s.toString().padLeft(2, '0');
  return h > 0
      ? '$h:${m.toString().padLeft(2, '0')}:$ss'
      : '${d.inMinutes}:$ss';
}

/// The text shared for an episode. With [at], [link] already carries `t` (see
/// `shareLinkAt`) and the text names the minute.
String shareEpisodeText(
  AppLocalizations l10n, {
  required String episode,
  required String podcast,
  required Uri link,
  Duration? at,
}) => at == null
    ? l10n.shareEpisodeText(
        episode,
        podcast,
        link.toString(),
        shareLandingUrl(l10n),
      )
    : l10n.shareEpisodeAtText(
        episode,
        podcast,
        shareTimeLabel(at),
        link.toString(),
        shareLandingUrl(l10n),
      );

String sharePodcastText(
  AppLocalizations l10n, {
  required String podcast,
  required Uri link,
}) => l10n.sharePodcastText(podcast, link.toString(), shareLandingUrl(l10n));

String shareRadioText(
  AppLocalizations l10n, {
  required String station,
  required Uri link,
}) => l10n.shareRadioText(station, link.toString(), shareLandingUrl(l10n));
