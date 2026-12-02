/// What the feeds say about creators' recommendations, people and highlights
/// (discovery, D22 phase 4). Local data only; nothing here is synced.
///
/// Pure Dart: the implementations live in `data/`.
library;

import 'podcast.dart';

/// Where a person shows up: a podcast ([guid] null: the person of the whole
/// show) or one of its episodes, with the [role] the feed gives there.
class PersonAppearance {
  const PersonAppearance({
    required this.feedUrl,
    required this.role,
    this.guid,
  });

  final Uri feedUrl;
  final String? guid;
  final String role;
}

/// Every place a person is found on this device, and how they were matched.
class PersonMatch {
  const PersonMatch({required this.byLink, required this.appearances});

  /// True when the people were joined by the link the feeds give for them
  /// (the same person with certainty); false when by name only (it may be a
  /// different person with the same name).
  final bool byLink;

  /// In a stable order; only podcasts the user follows and their stored
  /// episodes.
  final List<PersonAppearance> appearances;
}

/// The key two names are compared by: trimmed, white space collapsed, lower
/// case. Accents and punctuation are kept: "José" and "Jose" are different
/// names to it.
String personNameKey(String name) =>
    name.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();

/// The key two links are compared by: lower case scheme and host, no fragment,
/// no trailing slash on the path, default port dropped. Null for no link.
String? personLinkKey(Uri? href) {
  if (href == null) return null;
  final scheme = href.scheme.toLowerCase();
  final defaultPort = scheme == 'https' ? 443 : 80;
  final path = href.path.replaceFirst(RegExp(r'/+$'), '');
  return Uri(
    scheme: scheme,
    host: href.host.toLowerCase(),
    port: href.hasPort && href.port != defaultPort ? href.port : null,
    path: path,
    query: href.hasQuery ? href.query : null,
  ).toString();
}

abstract interface class DiscoveryRepository {
  /// The shows the creator of [feedUrl] recommends, in feed order; every item
  /// the feed named (the UI decides which it can open).
  Stream<List<PodrollItem>> watchPodroll(Uri feedUrl);

  /// The people of the show [feedUrl], in feed order.
  Stream<List<Person>> watchPodcastPeople(Uri feedUrl);

  /// The people of one episode, in feed order.
  Stream<List<Person>> watchEpisodePeople(Uri feedUrl, String guid);

  /// The highlight clips of one episode, in feed order.
  Stream<List<Soundbite>> watchSoundbites(Uri feedUrl, String guid);

  /// Where [person] shows up in the podcasts the user follows: by link when
  /// [person] has one, else by name ([personNameKey]).
  Stream<PersonMatch> watchPerson(Person person);
}
