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
                onPressed: () => unawaited(_open(context, ref, link)),
                icon: const Icon(Icons.open_in_new, size: 18),
                label: Text(l10n.ivooxPreviewListen),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _open(BuildContext context, WidgetRef ref, Uri url) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final message = AppLocalizations.of(context).podcastSupportOpenFailed;
    var opened = false;
    try {
      opened = await ref.read(externalLinkOpenerProvider).open(url.toString());
    } catch (_) {
      // Treated as not opened.
    }
    if (!opened) messenger?.showSnackBar(SnackBar(content: Text(message)));
  }
}
