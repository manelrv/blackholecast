import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/discovery.dart';
import '../../domain/podcast.dart';
import '../../domain/podcast_repository.dart' show normalizeFeedUrl;
import '../../l10n/generated/app_localizations.dart';
import '../../state/discover.dart';
import '../../state/providers.dart';
import '../discover/followable_discover_row.dart';
import '../episode/episode_actions_menu.dart';
import '../episode/episode_detail_screen.dart';
import '../podcast/podcast_screen.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import '../widgets/cover_image.dart';
import '../widgets/episode_parts.dart';
import '../widgets/readable_width.dart';
import 'person_widgets.dart';
import '../widgets/bhc_app_bar.dart';

/// The page of a person (`podcast:person`): header with the circular avatar,
/// the roles seen and how many podcasts, how they were matched, the podcasts
/// the user follows where they show up and the episodes they appear in,
/// newest first. Local data only: nothing is fetched.
///
/// The person is matched by the link the feed gives for them when [person] has
/// one (the same link in several feeds is the same person), otherwise by
/// name, which is said on the page: namesakes exist.
class PersonScreen extends ConsumerWidget {
  const PersonScreen({super.key, required this.person});

  final Person person;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    final match = ref.watch(personMatchProvider(person)).value;
    final subscriptions = ref.watch(subscriptionsProvider).value ?? const [];
    final byFeed = {
      for (final p in subscriptions) normalizeFeedUrl(p.feedUrl): p,
    };

    // What is stored on this device: an appearance in a podcast or episode
    // that is not there is skipped.
    final podcasts = <Podcast>[];
    final podcastRoles =
        <Uri, ({String? whole, String? first, int episodes})>{};
    final roles = <String>[];
    final episodes = <({Podcast podcast, Episode episode, String role})>[];
    for (final a in match?.appearances ?? const <PersonAppearance>[]) {
      final feed = normalizeFeedUrl(a.feedUrl);
      final podcast = byFeed[feed];
      if (podcast == null) continue;
      Episode? episode;
      if (a.guid != null) {
        episode = podcast.episodes.where((e) => e.guid == a.guid).firstOrNull;
        if (episode == null) continue;
      }
      if (!podcasts.contains(podcast)) podcasts.add(podcast);
      if (!roles.contains(a.role)) roles.add(a.role);
      final seen = podcastRoles[feed];
      podcastRoles[feed] = (
        whole: episode == null ? a.role : seen?.whole,
        first: seen?.first ?? a.role,
        episodes: (seen?.episodes ?? 0) + (episode == null ? 0 : 1),
      );
      if (episode != null) {
        episodes.add((podcast: podcast, episode: episode, role: a.role));
      }
    }
    // Stable: equal dates keep the order of the lookup.
    final sorted = [for (final (i, e) in episodes.indexed) (i, e)]
      ..sort((x, y) {
        final a = x.$2.episode.publishedAt;
        final b = y.$2.episode.publishedAt;
        final byDate = a == null && b == null
            ? 0
            : a == null
            ? 1
            : b == null
            ? -1
            : b.compareTo(a);
        return byDate != 0 ? byDate : x.$1.compareTo(y.$1);
      });

    final summary = [
      (roles.isEmpty ? [person.role] : roles)
          .map((r) => personRoleLabel(l10n, r))
          .join(', '),
      if (podcasts.isNotEmpty) l10n.personPodcastsCount(podcasts.length),
    ].join(' · ');
    final byLink = match?.byLink ?? person.href != null;

    return Scaffold(
      key: const ValueKey('person-screen'),
      appBar: BhcAppBar(),
      body: ReadableInset(
        builder: (context, inset) => ListView(
          padding: inset.add(const EdgeInsets.only(bottom: BhcSpacing.xl)),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
              child: Row(
                children: [
                  PersonAvatar(
                    name: person.name,
                    imageUrl: person.imageUrl,
                    size: 72,
                  ),
                  const SizedBox(width: BhcSpacing.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(
                            person.name,
                            style: theme.textTheme.headlineMedium,
                          ),
                        ),
                        Text(
                          summary,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: BhcSpacing.lg),
            byLink
                ? _Note(
                    key: const ValueKey('person-note-link'),
                    icon: Icons.link,
                    title: null,
                    body: l10n.personMatchedByLink,
                  )
                : _Note(
                    key: const ValueKey('person-note-name'),
                    icon: Icons.info_outline,
                    title: l10n.personMatchedByNameTitle,
                    body: l10n.personMatchedByNameBody,
                  ),
            if (podcasts.isNotEmpty) ...[
              DiscoverySectionHeader(l10n.personPodcastsTitle),
              for (final p in podcasts)
                ListTile(
                  key: ValueKey('person-podcast-${p.feedUrl}'),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: BhcSpacing.edge,
                  ),
                  leading: CoverImage(
                    url: p.imageUrl,
                    size: 48,
                    radius: BhcShapes.of(context).row,
                  ),
                  title: Text(
                    p.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    _podcastLine(
                      l10n,
                      podcastRoles[normalizeFeedUrl(p.feedUrl)]!,
                    ),
                  ),
                  onTap: () => unawaited(
                    Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => PodcastScreen(podcast: p),
                      ),
                    ),
                  ),
                ),
            ],
            _MorePodcasts(person: person, followed: byFeed.keys.toSet()),
            if (sorted.isNotEmpty) ...[
              DiscoverySectionHeader(
                l10n.personEpisodesTitle,
                subtitle: l10n.personEpisodesSubtitle,
              ),
              for (final (_, row) in sorted)
                _EpisodeRow(
                  key: ValueKey('person-episode-${row.episode.guid}'),
                  podcast: row.podcast,
                  episode: row.episode,
                  role: row.role,
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// "Host" for a person of the whole show, else "Guest · 2 episodes".
  static String _podcastLine(
    AppLocalizations l10n,
    ({String? whole, String? first, int episodes}) r,
  ) {
    final whole = r.whole;
    if (whole != null) return personRoleLabel(l10n, whole);
    return '${personRoleLabel(l10n, r.first!)} · '
        '${l10n.personPodcastEpisodes(r.episodes)}';
  }
}

/// "More from this person": the directory's podcasts that credit this name
/// (Discover T5), the ones the user does not follow, each with Follow. By name
/// only, whatever the page matched by; the directory is asked when the page
/// opens and nothing shows while it answers, fails or has nothing.
class _MorePodcasts extends ConsumerStatefulWidget {
  const _MorePodcasts({required this.person, required this.followed});

  final Person person;
  final Set<Uri> followed;

  @override
  ConsumerState<_MorePodcasts> createState() => _MorePodcastsState();
}

class _MorePodcastsState extends ConsumerState<_MorePodcasts> {
  /// Followed when the page opened: a podcast followed from here stays in the
  /// list as "Following" instead of vanishing under the finger.
  late final Set<Uri> _followedAtOpen = widget.followed;

  @override
  Widget build(BuildContext context) {
    final found =
        ref.watch(personPodcastsProvider(widget.person.name)).value ?? const [];
    final shown = [
      for (final p in found)
        if (!_followedAtOpen.contains(normalizeFeedUrl(p.feedUrl))) p,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('person-more'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DiscoverySectionHeader(
          l10n.discoverPersonMoreTitle,
          subtitle: l10n.discoverPersonMoreSubtitle,
        ),
        for (final p in shown)
          FollowableDiscoverRow(
            key: ValueKey('person-more-${p.feedUrl}'),
            podcast: p,
          ),
      ],
    );
  }
}

/// How the person was matched: a quiet line for a link, a visible warning card
/// for a name (not a detail to hide: nobody is credited with what another
/// person said).
class _Note extends StatelessWidget {
  const _Note({super.key, required this.icon, this.title, required this.body});

  final IconData icon;
  final String? title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = BhcColors.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
      padding: const EdgeInsets.all(BhcSpacing.md),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: BorderRadius.circular(BhcShapes.of(context).card),
        border: Border.all(color: colors.hairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: colors.text),
          const SizedBox(width: BhcSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  Text(title!, style: theme.textTheme.titleSmall),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EpisodeRow extends StatelessWidget {
  const _EpisodeRow({
    super.key,
    required this.podcast,
    required this.episode,
    required this.role,
  });

  final Podcast podcast;
  final Episode episode;
  final String role;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = BhcColors.of(context).muted;
    final length = episode.duration;
    final meta = [
      podcast.title,
      if (episode.publishedAt != null) l10n.episodeDate(episode.publishedAt!),
      if (length != null && length > Duration.zero) episodeLength(l10n, length),
    ].join(' · ');
    return EpisodeMenuRegion(
      podcast: podcast,
      episode: episode,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: BhcSpacing.edge),
        leading: CoverImage(
          url: episode.imageUrl ?? podcast.imageUrl,
          size: 48,
          radius: BhcShapes.of(context).row,
        ),
        title: Text(
          episode.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              personRoleLabel(l10n, role),
              style: theme.textTheme.bodySmall?.copyWith(
                color: muted,
                fontWeight: BhcType.label,
              ),
            ),
          ],
        ),
        onTap: () => unawaited(openEpisodeDetail(context, podcast, episode)),
      ),
    );
  }
}
