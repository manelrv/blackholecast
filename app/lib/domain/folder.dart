/// Podcast folders (D24): named, coloured groups of podcasts in the Library.
///
/// Pure Dart. The model and its validation mirror the server's rules for the
/// `folder` and `podcast_folder` sync kinds (`server/api/openapi.yaml`:
/// `SyncFolder`, `SyncPodcastFolder`), so an item that fails here is never
/// sent. A podcast is in at most one folder; a podcast in no folder is
/// "loose". Folders hold podcasts, never episodes.
library;

import 'dart:math';

import 'episode_state_repository.dart';
import 'new_episode.dart';
import 'podcast.dart';
import 'smart_list.dart'
    show
        SmartListColour,
        hasControlCharacter,
        isCanonicalUuid,
        isSyncableFeedUrl,
        newSmartListId;

export 'smart_list.dart' show SmartListColour, isCanonicalUuid;

/// The icon of a folder: a token from a small fixed set (the names are the
/// wire values; the app maps each to one of its own Material icons).
enum FolderIcon {
  folder,
  star,
  heart,
  news,
  tech,
  sports,
  music,
  kids,
  learn,
  comedy;

  static FolderIcon? fromToken(Object? token) {
    for (final i in values) {
      if (i.name == token) return i;
    }
    return null;
  }
}

/// What is wrong with a folder or a membership; the same checks the server
/// makes.
enum FolderIssue {
  /// Not a lower-case canonical UUID.
  id,

  /// Empty, blank, over 40 characters or with control characters.
  name,

  /// Outside 0 to 2^53-1.
  position,

  /// A feed URL the server would refuse.
  feedUrl,

  /// A membership naming a folder that does not exist or was deleted (the
  /// server would accept it, but writing it is a mistake: it would read as
  /// loose).
  unknownFolder,
}

const maxFolderNameLength = 40;
const maxFolderPosition = 9007199254740991;

/// A podcast folder.
class Folder {
  const Folder({
    required this.id,
    required this.name,
    required this.colour,
    required this.icon,
    required this.position,
    this.removed = false,
  });

  /// UUID v4 in lower-case canonical form (see [newFolderId]).
  final String id;
  final String name;
  final SmartListColour colour;
  final FolderIcon icon;

  /// Place in the manual order; equal values are allowed (ties: name, id).
  final int position;

  /// The tombstone of a deleted folder.
  final bool removed;

  /// The problems of the folder (empty when the server would accept it).
  Set<FolderIssue> get issues => {
    if (!isCanonicalUuid(id)) FolderIssue.id,
    if (name.runes.isEmpty ||
        name.runes.length > maxFolderNameLength ||
        name.trim().isEmpty ||
        hasControlCharacter(name))
      FolderIssue.name,
    if (position < 0 || position > maxFolderPosition) FolderIssue.position,
  };

  bool get isValid => issues.isEmpty;

  Folder copyWith({
    String? name,
    SmartListColour? colour,
    FolderIcon? icon,
    int? position,
    bool? removed,
  }) => Folder(
    id: id,
    name: name ?? this.name,
    colour: colour ?? this.colour,
    icon: icon ?? this.icon,
    position: position ?? this.position,
    removed: removed ?? this.removed,
  );

  @override
  bool operator ==(Object other) =>
      other is Folder &&
      other.id == id &&
      other.name == name &&
      other.colour == colour &&
      other.icon == icon &&
      other.position == position &&
      other.removed == removed;

  @override
  int get hashCode => Object.hash(id, name, colour, icon, position, removed);

  @override
  String toString() => 'Folder($id, $name)';
}

/// A new random UUID v4, lower case.
String newFolderId([Random? random]) => newSmartListId(random);

/// Whether the server accepts [url] as the feed URL of a membership: the
/// rules of an episode archive item (`isSyncableFeedUrl`).
bool isSyncableMembershipUrl(String url) => isSyncableFeedUrl(url);

/// Thrown by [FolderRepository] for input the server would refuse (or a
/// membership in an unknown folder); nothing is stored.
class InvalidFolderException implements Exception {
  const InvalidFolderException(this.issues);

  final Set<FolderIssue> issues;

  @override
  String toString() => 'InvalidFolderException($issues)';
}

/// The folders of this installation and which podcasts are in them, merged
/// with the other devices of the account by sync. Every write stamps the item
/// and queues it; a deleted folder stays as a tombstone.
///
/// Moving a podcast writes only its membership, never the folders. A
/// membership that names an unknown or deleted folder is read as loose.
abstract interface class FolderRepository {
  /// The folders that were not deleted in manual order (position, then name
  /// case-insensitive, then id); emits on listen and after every change.
  Stream<List<Folder>> watchAll();

  /// One folder, null when unknown or deleted.
  Future<Folder?> get(String id);

  /// The folder of each podcast now: normalized feed URL to folder id, only
  /// for memberships in a folder that exists; emits on listen and after every
  /// change. A loose podcast has no entry.
  Stream<Map<String, String>> watchMemberships();

  /// Stores a new folder with a fresh id, last in the order. The input is
  /// validated as given: throws [InvalidFolderException] (nothing stored)
  /// when it is not valid. The name is stored trimmed.
  Future<Folder> create({
    required String name,
    required SmartListColour colour,
    required FolderIcon icon,
  });

  /// Replaces name, colour and icon of the folder with [folder]'s id (same
  /// validation and trimming as [create]; the position is not changed here).
  /// An unknown or deleted id is ignored, and so is a folder that equals the
  /// stored one (no new stamp).
  Future<void> update(Folder folder);

  /// Moves the folder [delta] places in the order (negative is earlier); the
  /// folders are renumbered 0..n-1 and each one whose position changed is
  /// stamped and queued. Past either end, or an unknown id: nothing changes.
  Future<void> move(String id, int delta);

  /// Deletes the folder (a tombstone, so the deletion syncs) and releases its
  /// podcasts: each membership in it becomes null, stamped and queued. An
  /// unknown or already deleted id is ignored.
  Future<void> delete(String id);

  /// Puts the podcast of [feedUrl] (normalized) in the folder [folderId], or
  /// in none with null. Throws [InvalidFolderException] (nothing stored) for a
  /// feed URL the server would refuse, an id that is not a UUID, or a folder
  /// that does not exist. Putting a podcast where it already is writes
  /// nothing.
  Future<void> setFolder(Uri feedUrl, String? folderId);
}

/// One episode "Play new" queues.
typedef FolderPick = ({Podcast podcast, Episode episode});

/// The episodes "Play new" adds to the end of Up Next for a folder: for each
/// of [podcasts], in the order given, the episodes the folder card counts as
/// new at [now] (`newEpisodeCount`: published at most `newEpisodeWindow` ago,
/// so undated ones never; not played, not started, not archived), newest
/// first, leaving out those in [queued]. [states] holds the listening state by
/// episode (no entry: untouched).
List<FolderPick> folderPlayNewPicks(
  Iterable<Podcast> podcasts, {
  required DateTime now,
  Map<EpisodeRef, EpisodeState> states = const {},
  Set<EpisodeRef> queued = const {},
}) {
  final picks = <FolderPick>[];
  for (final podcast in podcasts) {
    final fresh = <Episode>[];
    for (final episode in podcast.episodes) {
      final at = episode.publishedAt;
      if (at == null || now.difference(at) > newEpisodeWindow) continue;
      final ref = EpisodeRef(podcast.feedUrl, episode.guid);
      final state = states[ref] ?? const EpisodeState();
      if (state.played ||
          state.position > Duration.zero ||
          state.archived ||
          queued.contains(ref)) {
        continue;
      }
      fresh.add(episode);
    }
    final indexed = [for (final (i, e) in fresh.indexed) (i, e)]
      ..sort((a, b) {
        final x = a.$2.publishedAt;
        final y = b.$2.publishedAt;
        if (x == null && y == null) return a.$1.compareTo(b.$1);
        if (x == null) return 1;
        if (y == null) return -1;
        final c = y.compareTo(x);
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    for (final (_, episode) in indexed) {
      picks.add((podcast: podcast, episode: episode));
    }
  }
  return picks;
}
