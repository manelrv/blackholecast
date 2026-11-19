import 'dart:async';

import 'package:blackholecast/domain/download_manager.dart';
import 'package:blackholecast/domain/podcast_repository.dart';

/// [LocalEpisodeFiles] over a map; [gate] makes lookups wait, [error] makes
/// them fail.
class FakeLocalEpisodeFiles implements LocalEpisodeFiles {
  FakeLocalEpisodeFiles([Map<(Uri, String), String>? files]) {
    files?.forEach((k, v) => _files[(normalizeFeedUrl(k.$1), k.$2)] = v);
  }

  final _files = <(Uri, String), String>{};
  final lookups = <(Uri, String)>[];
  final gates = <Completer<void>>[];
  Object? error;
  var gated = false;

  @override
  Future<String?> localPath(Uri feedUrl, String guid) async {
    lookups.add((feedUrl, guid));
    if (gated) {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
    }
    final e = error;
    if (e != null) throw e;
    return _files[(normalizeFeedUrl(feedUrl), guid)];
  }
}
