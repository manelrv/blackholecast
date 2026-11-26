import 'dart:async';

import '../../domain/browse_source.dart';
import '../../domain/browse_tree.dart';
import '../../domain/episode_state_repository.dart';
import '../../domain/podcast_repository.dart';
import '../../domain/queue_repository.dart';
import '../../domain/smart_list.dart';
import 'app_database.dart';
import 'smart_list_automation_data.dart';

/// The car's browse data from the device database (S2): the subscriptions,
/// the queue, the started episodes and states, and every smart list evaluated
/// as the app's own Lists do (`loadSmartListAutomationData`, read only).
class DriftBrowseSource implements BrowseSource {
  DriftBrowseSource({
    required this._db,
    required this._podcasts,
    required this._queue,
    required this._states,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final PodcastRepository _podcasts;
  final QueueRepository _queue;
  final EpisodeStateRepository _states;
  final DateTime Function() _clock;

  @override
  Future<BrowseData> load() async {
    final subscriptions = await _podcasts.watchSubscriptions().first;
    final queue = await _queue.watch().first;
    final started = await _states.watchStarted().first;
    final states = await _states.watchAll().first;
    final automation = await loadSmartListAutomationData(_db);
    final now = _clock();
    return BrowseData(
      subscriptions: subscriptions,
      queue: queue,
      started: started,
      states: states,
      smartLists: [
        for (final list in automation.lists)
          BrowseList(
            list,
            evaluateSmartList(
              list.definition,
              episodes: automation.episodes,
              states: automation.states,
              archived: automation.archived,
              downloads: automation.downloads,
              folderOf: automation.folderOf,
              now: now,
            ),
          ),
      ],
    );
  }

  @override
  Stream<void> get changes {
    late StreamController<void> controller;
    final subscriptions = <StreamSubscription<Object?>>[];
    controller = StreamController<void>(
      onListen: () {
        void forward(Stream<Object?> s) => subscriptions.add(
          s.listen((_) => controller.add(null), onError: (Object _) {}),
        );
        forward(_podcasts.watchSubscriptions());
        forward(_queue.watch());
        forward(_states.watchStarted());
        forward(_states.watchAll());
        forward(_db.select(_db.smartLists).watch());
      },
      onCancel: () async {
        for (final s in subscriptions) {
          await s.cancel();
        }
      },
    );
    return controller.stream;
  }
}
