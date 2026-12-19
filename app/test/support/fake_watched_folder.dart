import 'package:blackholecast/domain/watched_folder.dart';

/// In-memory [WatchedFolderStore].
class MemoryWatchedFolderStore implements WatchedFolderStore {
  WatchedFolder? folder;
  WatchedFolderProblem? problem;
  final ledger = <String, Map<String, int>>{};

  @override
  Future<WatchedFolder?> read() async => folder;

  @override
  Future<void> write(WatchedFolder? folder) async => this.folder = folder;

  @override
  Future<Map<String, int>> imported(String uri) async => {...?ledger[uri]};

  @override
  Future<void> markImported(String uri, Map<String, int> ids) async {
    ledger[uri] = {...?ledger[uri], ...ids};
  }

  @override
  Future<WatchedFolderProblem?> readProblem() async => problem;

  @override
  Future<void> writeProblem(WatchedFolderProblem? problem) async =>
      this.problem = problem;
}

/// A scripted [WatchedFolderPlatform]: [picked] is what the picker answers,
/// [entries] what a listing returns, and [listError] / [pickError] make the
/// platform throw.
class FakeWatchedFolderPlatform implements WatchedFolderPlatform {
  FakeWatchedFolderPlatform({this.available = true});

  @override
  final bool available;

  WatchedFolder? picked;
  WatchedFolderException? pickError;
  WatchedFolderException? listError;
  final entries = <WatchedEntry>[];
  final released = <String>[];
  final listed = <String>[];

  /// `(uri, document id)` of every stage call.
  final staged = <(String, String)>[];

  /// Document ids whose stage fails.
  final stageFails = <String>{};

  @override
  Future<WatchedFolder?> pick() async {
    if (pickError != null) throw pickError!;
    return picked;
  }

  @override
  Future<List<WatchedEntry>> list(String uri) async {
    listed.add(uri);
    if (listError != null) throw listError!;
    return [...entries];
  }

  @override
  Future<String> stage(String uri, String documentId) async {
    staged.add((uri, documentId));
    if (stageFails.contains(documentId)) {
      throw const WatchedFolderException(WatchedFolderProblem.missing);
    }
    return '/cache/incoming_audio/$documentId';
  }

  @override
  Future<void> release(String uri) async => released.add(uri);
}
