import 'package:material_ui/material_ui.dart';

import '../../domain/plain_text.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_effects.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/format_bytes.dart';

/// Soft radial glow behind the header cover: the same tint idea as the
/// player's (`BhcColors.glow` at `glowOpacity`), calmer and fixed.
class PodcastHeaderGlow extends StatelessWidget {
  const PodcastHeaderGlow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = BhcColors.of(context);
    final falloff = BhcEffects.of(context).glowFalloff;
    final tint = colors.glow;
    return DecoratedBox(
      key: const ValueKey('podcast-glow'),
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: const Alignment(0, -0.5),
          radius: 0.9,
          colors: [
            tint.withValues(alpha: colors.glowOpacity),
            tint.withValues(alpha: colors.glowOpacity * falloff),
            tint.withValues(alpha: 0),
          ],
          stops: const [0, 0.58, 0.9],
        ),
      ),
      child: child,
    );
  }
}

/// "758 episodes · 3 downloaded · 188 MB": only counts the app has. The
/// downloaded part is left out when nothing is downloaded.
String podcastMetaLine(
  AppLocalizations l10n,
  String locale, {
  required int episodes,
  required int downloaded,
  required int bytes,
}) => [
  l10n.podcastEpisodeCount(episodes),
  if (downloaded > 0) ...[
    l10n.podcastDownloadedCount(downloaded),
    formatBytes(bytes, locale),
  ],
].join(' · ');

/// Large cover over the glow, title, author, the quiet meta line and the
/// podcast settings button (unsubscribing is in the screen's menu).
class PodcastHeader extends StatelessWidget {
  const PodcastHeader({
    super.key,
    required this.podcast,
    required this.episodes,
    required this.downloaded,
    required this.downloadedBytes,
    this.onSettings,
    this.onFollow,
    this.following = false,
  });

  final Podcast podcast;
  final int episodes;
  final int downloaded;
  final int downloadedBytes;

  /// Opens the podcast settings; null (a podcast that is not followed) leaves
  /// the button out.
  final VoidCallback? onSettings;

  /// Follows the podcast: the preview of a podcast that is not followed shows
  /// Follow instead of the settings. Null leaves the button out.
  final VoidCallback? onFollow;

  /// A follow is in progress: Follow shows a spinner and does nothing.
  final bool following;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final locale = Localizations.localeOf(context).toString();
    final author = podcast.author == null
        ? null
        : decodeHtmlEntities(podcast.author!);
    return PodcastHeaderGlow(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          BhcSpacing.edge,
          BhcSpacing.sm,
          BhcSpacing.edge,
          BhcSpacing.lg,
        ),
        child: Column(
          children: [
            CoverImage(
              key: const ValueKey('podcast-cover'),
              url: podcast.imageUrl,
              size: 168,
              radius: BhcShapes.of(context).tile,
            ),
            const SizedBox(height: BhcSpacing.lg),
            Semantics(
              header: true,
              child: Text(
                decodeHtmlEntities(podcast.title),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.displayMedium?.copyWith(fontSize: 26),
              ),
            ),
            if (author != null) ...[
              const SizedBox(height: BhcSpacing.xs),
              Text(
                author,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge?.copyWith(color: colors.muted),
              ),
            ],
            const SizedBox(height: BhcSpacing.xs),
            Text(
              podcastMetaLine(
                l10n,
                locale,
                episodes: episodes,
                downloaded: downloaded,
                bytes: downloadedBytes,
              ),
              key: const ValueKey('podcast-meta'),
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
            ),
            const SizedBox(height: BhcSpacing.lg),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (onFollow != null)
                  FilledButton(
                    key: const ValueKey('podcast-follow'),
                    onPressed: following ? null : onFollow,
                    child: following
                        ? const SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(l10n.searchFollow),
                  ),
                if (onSettings != null)
                  IconButton(
                    key: const ValueKey('podcast-settings'),
                    tooltip: l10n.podcastMenuSettings,
                    onPressed: onSettings,
                    icon: const Icon(Icons.settings_outlined),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The podcast description: plain text, three lines, with More / Less when
/// it is longer.
class PodcastAbout extends StatefulWidget {
  const PodcastAbout({super.key, required this.description});

  /// The feed's description, possibly HTML.
  final String description;

  @override
  State<PodcastAbout> createState() => _PodcastAboutState();
}

class _PodcastAboutState extends State<PodcastAbout> {
  static const _lines = 3;
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final text = plainTextFromHtml(widget.description);
    if (text.isEmpty) return const SizedBox.shrink();
    final style = theme.textTheme.bodyMedium?.copyWith(color: colors.muted);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        BhcSpacing.edge,
        0,
        BhcSpacing.edge,
        BhcSpacing.md,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: _lines,
          )..layout(maxWidth: box.maxWidth);
          final overflows = painter.didExceedMaxLines;
          painter.dispose();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.podcastAbout,
                style: theme.textTheme.titleLarge,
                semanticsLabel: l10n.podcastAbout,
              ),
              const SizedBox(height: BhcSpacing.sm),
              Text(
                text,
                key: const ValueKey('podcast-about-text'),
                style: style,
                maxLines: _expanded ? null : _lines,
                overflow: _expanded ? null : TextOverflow.ellipsis,
              ),
              if (overflows)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    key: const ValueKey('podcast-about-toggle'),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 36),
                      alignment: AlignmentDirectional.centerStart,
                    ),
                    onPressed: () => setState(() => _expanded = !_expanded),
                    child: Text(
                      _expanded ? l10n.podcastAboutLess : l10n.podcastAboutMore,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
