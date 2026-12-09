import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/images/cover_cache_manager.dart';
import '../../domain/podcast.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart';
import '../theme/bhc_colors.dart';
import '../theme/bhc_tokens.dart';
import '../theme/bhc_shapes.dart';
import 'person_screen.dart';

/// The initials shown for a person without an image: the first letter of the
/// first and of the last word of the name (one letter for a single word), in
/// upper case; `?` when the name has no letter or digit.
String personInitials(String name) {
  final letters = RegExp(r'[\p{L}\p{N}]', unicode: true);
  final firsts = <String>[
    for (final word in name.trim().split(RegExp(r'\s+')))
      ?letters.firstMatch(word)?.group(0)?.toUpperCase(),
  ];
  if (firsts.isEmpty) return '?';
  return firsts.length == 1 ? firsts.first : firsts.first + firsts.last;
}

/// The words for a `podcast:person` role: the three the product names in each
/// language, and for any other role the text the feed wrote with a capital.
String personRoleLabel(AppLocalizations l10n, String role) =>
    switch (role.trim().toLowerCase()) {
      'host' => l10n.personRoleHost,
      'co-host' || 'cohost' => l10n.personRoleCoHost,
      'guest' => l10n.personRoleGuest,
      final other =>
        other.isEmpty ? other : other[0].toUpperCase() + other.substring(1),
    };

/// A person's picture as a circle (circle = person, rounded square = podcast;
/// design/system.md): the image from the feed, or the initials on
/// `surfaceContainerHighest` while there is none, it loads or it fails.
class PersonAvatar extends ConsumerWidget {
  const PersonAvatar({
    super.key,
    required this.name,
    required this.imageUrl,
    required this.size,
  });

  final String name;
  final Uri? imageUrl;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).colorScheme;
    final initials = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      color: colors.surfaceContainerHighest,
      child: Text(
        personInitials(name),
        style: TextStyle(
          fontSize: size * 0.36,
          fontWeight: BhcType.label,
          color: colors.onSurfaceVariant,
        ),
      ),
    );
    final url = imageUrl;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: ClipOval(
          child: url == null
              ? initials
              : CachedNetworkImage(
                  imageUrl: url.toString(),
                  cacheManager: ref.watch(coverCacheManagerProvider),
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  maxWidthDiskCache: coverDiskSide,
                  maxHeightDiskCache: coverDiskSide,
                  memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                      .round()
                      .clamp(1, coverDiskSide),
                  fadeInDuration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : BhcMotion.of(context).fade,
                  placeholder: (_, _) => initials,
                  errorWidget: (_, _, _) => initials,
                ),
        ),
      ),
    );
  }
}

/// A block heading with an optional muted line under it, like the section
/// heads of the Library (`titleLarge`).
class DiscoverySectionHeader extends StatelessWidget {
  const DiscoverySectionHeader(
    this.title, {
    super.key,
    this.subtitle,
    this.inset = BhcSpacing.edge,
  });

  final String title;
  final String? subtitle;

  /// Space at both sides.
  final double inset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(inset, BhcSpacing.xl, inset, BhcSpacing.sm),
      child: Semantics(
        header: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleLarge),
            if (subtitle != null)
              Text(
                subtitle!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: BhcColors.of(context).muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Opens the page of [person] (full page, like the other detail screens).
Future<void> openPerson(BuildContext context, Person person) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => PersonScreen(person: person)));

/// A horizontal row of people: circular avatar, name and role; each opens the
/// person's page.
class PeopleRow extends StatelessWidget {
  const PeopleRow({
    super.key,
    required this.people,
    this.inset = BhcSpacing.edge,
  });

  final List<Person> people;

  /// Space at both ends of the row.
  final double inset;

  static const _tileWidth = 88.0;
  static const _avatar = 64.0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = BhcColors.of(context).muted;
    return SizedBox(
      height: 132,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: inset),
        itemCount: people.length,
        separatorBuilder: (_, _) => const SizedBox(width: BhcSpacing.sm),
        itemBuilder: (context, i) {
          final person = people[i];
          return Semantics(
            button: true,
            label: l10n.personOpen(person.name),
            excludeSemantics: true,
            child: InkWell(
              key: ValueKey('person-${person.name}'),
              customBorder: BhcShapes.of(context)
                  .border(BhcShapes.of(context).card),
              onTap: () => unawaited(openPerson(context, person)),
              child: SizedBox(
                width: _tileWidth,
                child: Column(
                  children: [
                    PersonAvatar(
                      key: ValueKey('person-avatar-${person.name}'),
                      name: person.name,
                      imageUrl: person.imageUrl,
                      size: _avatar,
                    ),
                    const SizedBox(height: BhcSpacing.xs),
                    Text(
                      person.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelLarge,
                    ),
                    Text(
                      personRoleLabel(l10n, person.role),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(color: muted),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// "People": the people of a podcast, from its feed. Nothing without any.
class PodcastPeopleSection extends ConsumerWidget {
  const PodcastPeopleSection({super.key, required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people =
        ref.watch(podcastPeopleProvider(podcast.feedUrl)).value ?? const [];
    if (people.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return Column(
      key: const ValueKey('podcast-people'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DiscoverySectionHeader(
          l10n.discoveryPeopleTitle,
          subtitle: l10n.discoveryPeopleSubtitle,
        ),
        PeopleRow(people: people),
      ],
    );
  }
}

/// "In this episode": the people of an episode. Nothing without any.
class EpisodePeopleSection extends ConsumerWidget {
  const EpisodePeopleSection({
    super.key,
    required this.podcast,
    required this.episode,
    this.inset = 0,
  });

  final Podcast podcast;
  final Episode episode;

  /// Space at both sides (the episode detail already pads its content).
  final double inset;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final people =
        ref
            .watch(episodePeopleProvider((podcast.feedUrl, episode.guid)))
            .value ??
        const [];
    if (people.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('episode-people'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DiscoverySectionHeader(
          AppLocalizations.of(context).discoveryInThisEpisode,
          inset: inset,
        ),
        PeopleRow(people: people, inset: inset),
      ],
    );
  }
}
