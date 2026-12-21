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

  /// Every pin and unpin, in order: ('pin' | 'unpin', feed, guid).
  final pinCalls = <(String, Uri, String)>[];

  /// Pins, unpins and lookups in the order they happened ('pin:A', ...).
  final events = <String>[];
  final gates = <Completer<void>>[];
  Object? error;
  var gated = false;

  /// GUIDs whose [pin] is refused (a file that is being deleted).
  final refusePin = <String>{};

  /// After this many lookups the files are gone (a download removed
  /// meanwhile); null keeps them.
  int? vanishAfterLookups;

  @override
  bool pin(Uri feedUrl, String guid) {
    pinCalls.add(('pin', feedUrl, guid));
    events.add('pin:$guid');
    return !refusePin.contains(guid);
  }

  @override
  void unpin(Uri feedUrl, String guid) {
    pinCalls.add(('unpin', feedUrl, guid));
    events.add('unpin:$guid');
  }

  @override
  Future<String?> localPath(Uri feedUrl, String guid) async {
    lookups.add((feedUrl, guid));
    events.add('lookup:$guid');
    if (gated) {
      final gate = Completer<void>();
      gates.add(gate);
      await gate.future;
    }
    final e = error;
    if (e != null) throw e;
    final vanish = vanishAfterLookups;
    if (vanish != null && lookups.length > vanish) return null;
    return _files[(normalizeFeedUrl(feedUrl), guid)];
  }
}
