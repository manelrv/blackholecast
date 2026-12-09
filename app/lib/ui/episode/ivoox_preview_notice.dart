import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/ivoox_preview.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';

/// The length of the preview when iVoox serves only a preview of [episode]
/// (`domain/ivoox_preview.dart`); null for a whole episode, while the check
/// runs, when it fails, and for episodes outside iVoox (never checked).
Duration? watchIvooxPreview(WidgetRef ref, Episode episode) {
  final url = episode.enclosure.url;
  if (!isIvooxAudio(url) ||
      episode.enclosure.lengthBytes == null ||
      episode.duration == null) {
    return null;
  }
  final served = ref.watch(ivooxServedBytesProvider(url)).value;
  return served == null
      ? null
      : ivooxPreviewLength(episode, servedBytes: served);
}

/// Says that [episode] is only an iVoox preview, before it is played, with a
/// button that opens the episode's page on iVoox (its item link), else the
/// podcast's page; no button when the feed has neither. Nothing shows for a
/// whole episode.
class IvooxPreviewNotice extends ConsumerWidget {
  const IvooxPreviewNotice({
    super.key,
    required this.podcast,
    required this.episode,
  });

  final Podcast podcast;
  final Episode episode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final preview = watchIvooxPreview(ref, episode);
    if (preview == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final link = episode.link ?? podcast.link;
    return Padding(
      key: const ValueKey('ivoox-preview-notice'),
      padding: const EdgeInsets.only(top: BhcSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, color: colors.muted),
              const SizedBox(width: BhcSpacing.sm),
              Expanded(
                child: Text(
                  l10n.ivooxPreviewNotice(previewMinutes(preview)),
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          if (link != null)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('ivoox-preview-listen'),
                onPressed: () =>
                    unawaited(openIvooxListenLink(context, ref, link)),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(l10n.ivooxPreviewListen),
              ),
            ),
        ],
      ),
    );
  }
}

/// Opens [url] (the "Listen on iVoox" button); says so when it cannot. Our
/// player pauses first: the user goes to listen to the full episode there.
Future<void> openIvooxListenLink(
  BuildContext context,
  WidgetRef ref,
  Uri url,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final message = AppLocalizations.of(context).podcastSupportOpenFailed;
  try {
    await ref.read(episodePlayerProvider).pause();
  } catch (_) {
    // Opening the link matters more than the pause.
  }
  var opened = false;
  try {
    opened = await ref.read(externalLinkOpenerProvider).open(url.toString());
  } catch (_) {
    // Treated as not opened.
  }
  if (!opened) messenger?.showSnackBar(SnackBar(content: Text(message)));
}

/// Says, with a bottom notice, that the episode that starts playing is an
/// iVoox preview (S5): from the row, the queue, the next episode or the
/// detail. Once per episode for the session; one probe per episode (shared
/// with the rows and the screens). Draws nothing.
class IvooxPreviewOnPlay extends ConsumerStatefulWidget {
  const IvooxPreviewOnPlay({super.key});

  @override
  ConsumerState<IvooxPreviewOnPlay> createState() => _IvooxPreviewOnPlayState();
}

class _IvooxPreviewOnPlayState extends ConsumerState<IvooxPreviewOnPlay> {
  final _said = <String>{};

  @override
  Widget build(BuildContext context) {
    // Only the playing episode matters, not the position ticks.
    final playing = ref.watch(
      playbackStateProvider.select((s) {
        final state = s.value;
        return state != null && state.playing
            ? (podcast: state.podcast, episode: state.episode)
            : null;
      }),
    );
    final episode = playing?.episode;
    final podcast = playing?.podcast;
    if (episode != null && podcast != null) {
      final url = episode.enclosure.url;
      final key = '${podcast.feedUrl}|${episode.guid}';
      if (isIvooxAudio(url) &&
          episode.enclosure.lengthBytes != null &&
          episode.duration != null &&
          !_said.contains(key)) {
        final served = ref.watch(ivooxServedBytesProvider(url)).value;
        final preview = served == null
            ? null
            : ivooxPreviewLength(episode, servedBytes: served);
        if (preview != null) {
          _said.add(key);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _show(podcast, episode, preview);
          });
        }
      }
    }
    return const SizedBox.shrink();
  }

  void _show(Podcast podcast, Episode episode, Duration preview) {
    final l10n = AppLocalizations.of(context);
    final link = episode.link ?? podcast.link;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(l10n.ivooxPreviewNotice(previewMinutes(preview))),
        action: link == null
            ? null
            : SnackBarAction(
                label: l10n.ivooxPreviewListen,
                onPressed: () =>
                    unawaited(openIvooxListenLink(context, ref, link)),
              ),
      ),
    );
  }
}
