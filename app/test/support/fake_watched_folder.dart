import 'dart:async';

import 'package:blackholecast/domain/watched_folder.dart';

import 'staging_area.dart';

/// In-memory [WatchedFolderStore].
class MemoryWatchedFolderStore implements WatchedFolderStore {
  WatchedFolder? folder;
  WatchedFolderProblem? problem;
  final ledger = <String, Map<String, int>>{};

  @override
  Future<WatchedFolder?> read() async {
    if (failRead) throw StateError('settings read failed');
    return folder;
  }

  @override
  Future<void> write(WatchedFolder? folder) async => this.folder = folder;

  @override
  Future<Map<String, int>> imported(String uri) async => {...?ledger[uri]};

  /// Makes `markImported` fail (a database error).
  bool failMark = false;

  /// Makes `read` fail (a settings read error).
  bool failRead = false;

  @override
  Future<void> markImported(String uri, Map<String, int> ids) async {
    if (failMark) throw StateError('ledger write failed');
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
  FakeWatchedFolderPlatform({this.available = true, this.area});

  /// Where staged files are made (a real file, as native does).
  final StagingArea? area;

  @override
  final bool available;

  WatchedFolder? picked;

  /// When set, `pick` waits for it (the user is in the system picker).
  Completer<void>? pickGate;
  WatchedFolderException? pickError;
  WatchedFolderException? listError;
  final entries = <WatchedEntry>[];
  final released = <String>[];

  /// When set, `release` waits for it.
  Completer<void>? releaseGate;
  final listed = <String>[];

  /// `(uri, document id)` of every stage call.
  final staged = <(String, String)>[];

  @override
  Future<WatchedFolder?> pick() async {
    await pickGate?.future;
    if (pickError != null) throw pickError!;
    return picked;
  }

  @override
  Future<List<WatchedEntry>> list(String uri) async {
    listed.add(uri);
    if (listError != null) throw listError!;
    return [...entries];
  }

  /// Document ids whose stage waits for the completer.
  final stageGates = <String, Completer<void>>{};

  /// What stage throws for a document id.
  final stageErrors = <String, Object>{};

  @override
  Future<String> stage(String uri, String documentId) async {
    staged.add((uri, documentId));
    final gate = stageGates[documentId];
    if (gate != null) await gate.future;
    final error = stageErrors[documentId];
    if (error != null) throw error;
    return area!.file('doc_${documentId.hashCode.abs()}').path;
  }

  @override
  Future<void> release(String uri) async {
    await releaseGate?.future;
    released.add(uri);
  }
}
