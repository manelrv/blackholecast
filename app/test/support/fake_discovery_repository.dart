import 'package:blackholecast/domain/discovery.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// In-memory [DiscoveryRepository] for widget tests. Set the maps before the
/// screen is opened; [match] decides what a person lookup finds.
class FakeDiscoveryRepository implements DiscoveryRepository {
  /// Podroll by feed URL.
  final podroll = <Uri, List<PodrollItem>>{};

  /// People of a podcast by feed URL.
  final podcastPeople = <Uri, List<Person>>{};

  /// People of an episode by (feed URL, guid).
  final episodePeople = <(Uri, String), List<Person>>{};

  /// Soundbites by (feed URL, guid).
  final soundbites = <(Uri, String), List<Soundbite>>{};

  /// The match of a person lookup; empty by default.
  PersonMatch Function(Person person) match = (_) =>
      const PersonMatch(byLink: false, appearances: []);

  final lookups = <Person>[];

  @override
  Stream<List<PodrollItem>> watchPodroll(Uri feedUrl) =>
      Stream.value(podroll[normalizeFeedUrl(feedUrl)] ?? const []);

  @override
  Stream<List<Person>> watchPodcastPeople(Uri feedUrl) =>
      Stream.value(podcastPeople[normalizeFeedUrl(feedUrl)] ?? const []);

  @override
  Stream<List<Person>> watchEpisodePeople(Uri feedUrl, String guid) =>
      Stream.value(
        episodePeople[(normalizeFeedUrl(feedUrl), guid)] ?? const [],
      );

  @override
  Stream<List<Soundbite>> watchSoundbites(Uri feedUrl, String guid) =>
      Stream.value(soundbites[(normalizeFeedUrl(feedUrl), guid)] ?? const []);

  @override
  Stream<PersonMatch> watchPerson(Person person) {
    lookups.add(person);
    return Stream.value(match(person));
  }
}
