import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/domain/transcript.dart';

/// In-memory [TranscriptPreferences].
class FakeTranscriptPreferences implements TranscriptPreferences {
  final stored = <String, String>{};

  @override
  Future<String?> language(Uri feedUrl) async =>
      stored[normalizeFeedUrl(feedUrl).toString()];

  @override
  Future<void> setLanguage(Uri feedUrl, String? language) async {
    final key = normalizeFeedUrl(feedUrl).toString();
    if (language == null) {
      stored.remove(key);
    } else {
      stored[key] = language;
    }
  }
}
