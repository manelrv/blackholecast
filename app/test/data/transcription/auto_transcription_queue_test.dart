import 'dart:async';

import 'package:blackholecast/data/transcription/auto_transcription_queue.dart';
import 'package:blackholecast/domain/account_repository.dart';
import 'package:blackholecast/domain/auto_transcription.dart';
import 'package:blackholecast/domain/download.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_playback_settings.dart';
import 'package:blackholecast/domain/transcription_jobs.dart';
import 'package:blackholecast/domain/transcription_model.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../support/fake_account_repository.dart';
import '../../support/fake_auto_transcription_support.dart';
import '../../support/fake_download_manager.dart';
import '../../support/fake_low_battery_status.dart';
import '../../support/fake_model_manager.dart';
import '../../support/fake_podcast_playback_settings_repository.dart';
import '../../support/fake_podcast_repository.dart';
import '../../support/fake_transcription_jobs.dart';

final enabledAt = DateTime.utc(2026, 12, 1);
final after = DateTime.utc(2026, 12, 2);
final before = DateTime.utc(2026, 11, 20);

Episode ep(String guid, {DateTime? published, List<TranscriptRef>? refs}) =>
    Episode(
      guid: guid,
      title: 'Episode $guid',
      enclosure: Enclosure(url: Uri.parse('https://cdn.example/$guid.mp3')),
      publishedAt: published ?? after,
      transcripts: refs ?? const [],
    );

Podcast pod(String name, List<Episode> episodes, {String? language = 'es'}) =>
    Podcast(
      feedUrl: Uri.parse('https://$name.example/feed'),
      title: name,
      language: language,
      episodes: episodes,
    );

/// Lets the queue's asynchronous work run.
Future<void> settle() async {
  for (var i = 0; i < 40; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class Harness {
  Harness({
    List<Podcast> podcasts = const [],
    bool flag = true,
    DateTime? on,
    AccountState account = const SignedIn(email: 'a@b.c'),
    bool modelReady = true,
    String locale = 'en-US',
  }) : podcasts = FakePodcastRepository(podcasts),
       prefs = FakeAutoTranscriptionPreferences(on) {
    accounts = FakeAccountRepository(account);
    if (modelReady) {
      models.set(TranscriptionModelId.standard, const ModelStatus.ready());
    }
    queue = EngineAutoTranscriptionQueue(
      platformEnabled: flag,
      preferences: prefs,
      account: accounts.watch(),
      transcripts: transcripts,
      podcasts: this.podcasts,
      podcastSettings: podcastSettings,
      downloads: downloads,
      jobs: jobs,
      models: models,
      modelPreferences: FakeTranscriptionModelPreferences(),
      manualRequested: manual.stream,
      lowBattery: battery.watch(),
      deviceLanguage: () => locale,
      settingsStamp: (feed) async* {
        yield _stamps[feed];
        await for (final changed in _stampChanges.stream) {
          if (changed == feed) yield _stamps[feed];
        }
      },
    );
    states = [];
    sub = queue.watch().listen(states.add);
  }

  final FakePodcastRepository podcasts;
  final FakeAutoTranscriptionPreferences prefs;
  late final FakeAccountRepository accounts;
  final transcripts = FakeGeneratedTranscriptSyncState();
  final podcastSettings = FakePodcastPlaybackSettingsRepository();
  final downloads = FakeDownloadManager();
  final jobs = FakeTranscriptionJobs();
  final models = FakeModelManager();
  final manual = StreamController<bool>.broadcast();
  final battery = FakeLowBatteryStatus();
  final _stamps = <Uri, DateTime>{};
  final _stampChanges = StreamController<Uri>.broadcast();
  late final EngineAutoTranscriptionQueue queue;
  late final List<AutoTranscriptionState> states;
  late final StreamSubscription<AutoTranscriptionState> sub;

  Uri feed(String name) => Uri.parse('https://$name.example/feed');

  /// The settings of [name] last changed at [at] (their sync stamp).
  void stamp(String name, DateTime at) {
    _stamps[feed(name)] = at;
    _stampChanges.add(feed(name));
  }

  /// The download of [guid] reaches `downloaded`.
  void finishDownload(String name, String guid) => downloads.seed(
    EpisodeDownload(
      feedUrl: feed(name),
      guid: guid,
      status: DownloadStatus.downloaded,
      createdAt: DateTime.utc(2026, 12, 2),
    ),
  );

  void userDownloaded(String name, String guid) => finishDownload(name, guid);

  void jobDone(String name, String guid) {
    transcripts.add(feed(name), guid);
    jobs.set(feed(name), guid, const TranscriptionJobState.done());
  }

  Future<void> dispose() async {
    await sub.cancel();
    await queue.dispose();
  }
}

void main() {
  late Harness h;
  tearDown(() async => h.dispose());

  group('selection', () {
    test(
      'always: transcribed even when the general setting would not say so '
      '(general on is required); never: left out; null: follows general',
      () async {
        h = Harness(
          podcasts: [
            pod('al', [ep('a1')]),
            pod('ne', [ep('n1')]),
            pod('nu', [ep('u1')]),
          ],
          on: enabledAt,
        );
        h.podcastSettings.seed(
          h.feed('al'),
          const PodcastPlaybackSettings(autoTranscribe: AutoTranscribe.always),
        );
        h.podcastSettings.seed(
          h.feed('ne'),
          const PodcastPlaybackSettings(autoTranscribe: AutoTranscribe.never),
        );
        await settle();
        expect(h.queue.pending.map((i) => i.episode.guid).toSet(), {
          'a1',
          'u1',
        });
      },
    );

    test(
      'episodes published before enabledAt, undated ones, ones that list '
      'a feed transcript and ones with a generated transcript are skipped',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [
              ep('old', published: before),
              Episode(
                guid: 'undated',
                title: 'u',
                enclosure: Enclosure(url: Uri.parse('https://x/u.mp3')),
              ),
              ep(
                'feed',
                refs: [
                  TranscriptRef(
                    url: Uri.parse('https://x/t.vtt'),
                    mimeType: 'text/vtt',
                  ),
                ],
              ),
              ep('gen'),
              ep('ok'),
            ]),
          ],
          on: enabledAt,
        );
        h.transcripts.add(h.feed('p'), 'gen');
        await settle();
        expect(h.queue.pending.map((i) => i.episode.guid), ['ok']);
      },
    );

    test('newest first', () async {
      h = Harness(
        podcasts: [
          pod('p', [
            ep('a', published: DateTime.utc(2026, 12, 2)),
            ep('b', published: DateTime.utc(2026, 12, 3)),
          ]),
        ],
        on: enabledAt,
      );
      await settle();
      expect(h.queue.pending.map((i) => i.episode.guid), ['b', 'a']);
    });
  });

  group('inert', () {
    test('platform flag off: nothing happens', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')]),
        ],
        flag: false,
        on: enabledAt,
      );
      await settle();
      expect(h.queue.state, isA<AutoTranscriptionIdle>());
      expect(h.queue.pending, isEmpty);
      expect(h.downloads.enqueueCalls, isEmpty);
      expect(h.jobs.starts, isEmpty);
    });

    test('general setting off: nothing happens for podcasts that follow it, '
        'and for an always podcast without a stamp', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')]),
          pod('q', [ep('b')]),
        ],
      );
      h.podcastSettings.seed(
        h.feed('p'),
        const PodcastPlaybackSettings(autoTranscribe: AutoTranscribe.always),
      );
      await settle();
      expect(h.queue.state, isA<AutoTranscriptionIdle>());
      expect(h.queue.pending, isEmpty);
      expect(h.downloads.enqueueCalls, isEmpty);
    });

    test('no default model ready: nothing happens until it is', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')]),
        ],
        on: enabledAt,
        modelReady: false,
      );
      await settle();
      expect(
        h.queue.state,
        const AutoTranscriptionPaused(
          AutoTranscriptionPauseReason.modelNotReady,
        ),
      );
      expect(h.queue.pending, isEmpty);
      expect(h.downloads.enqueueCalls, isEmpty);
      h.models.set(TranscriptionModelId.standard, const ModelStatus.ready());
      await settle();
      expect(h.downloads.enqueueCalls, hasLength(1));
    });
  });

  group('always rules (S14)', () {
    const always = PodcastPlaybackSettings(
      autoTranscribe: AutoTranscribe.always,
    );
    const never = PodcastPlaybackSettings(autoTranscribe: AutoTranscribe.never);
    final stamped = DateTime.utc(2026, 12, 1, 12);
    final published = DateTime.utc(2026, 12, 1, 18);
    final early = DateTime.utc(2026, 12, 1, 6);

    List<String> guids() => h.queue.pending.map((i) => i.episode.guid).toList();

    test('general off, always + stamp: only episodes after the stamp, and '
        'the queue works', () async {
      h = Harness(
        podcasts: [
          pod('p', [
            ep('new', published: published),
            ep('old', published: early),
          ]),
        ],
      );
      h.podcastSettings.seed(h.feed('p'), always);
      h.stamp('p', stamped);
      await settle();
      expect(guids(), ['new']);
      expect(h.downloads.enqueueCalls, hasLength(1));
    });

    test('general on, stamp later than enabledAt: the stamp is the reference '
        '(turning Always on does not queue the back catalogue)', () async {
      h = Harness(
        podcasts: [
          pod('p', [
            ep('new', published: published),
            ep('mid', published: early),
          ]),
        ],
        on: enabledAt,
      );
      h.podcastSettings.seed(h.feed('p'), always);
      h.stamp('p', stamped);
      await settle();
      expect(guids(), ['new']);
    });

    test('general on, stamp earlier than enabledAt: enabledAt is the '
        'reference', () async {
      h = Harness(
        podcasts: [
          pod('p', [
            ep('new', published: after),
            ep('mid', published: DateTime.utc(2026, 11, 25)),
          ]),
        ],
        on: enabledAt,
      );
      h.podcastSettings.seed(h.feed('p'), always);
      h.stamp('p', DateTime.utc(2026, 11, 22));
      await settle();
      expect(guids(), ['new']);
    });

    test('general on, always without a stamp: enabledAt is the '
        'reference', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('new'), ep('old', published: before)]),
        ],
        on: enabledAt,
      );
      h.podcastSettings.seed(h.feed('p'), always);
      await settle();
      expect(guids(), ['new']);
    });

    test('general off: a podcast that follows it and a never podcast stay '
        'out while another is always', () async {
      h = Harness(
        podcasts: [
          pod('al', [ep('a1', published: published)]),
          pod('fo', [ep('f1', published: published)]),
          pod('ne', [ep('n1', published: published)]),
        ],
      );
      h.podcastSettings.seed(h.feed('al'), always);
      h.stamp('al', stamped);
      h.podcastSettings.seed(h.feed('ne'), never);
      h.stamp('ne', stamped);
      await settle();
      expect(guids(), ['a1']);
    });

    test('general on: never stays out even with a stamp; null follows the '
        'general reference', () async {
      h = Harness(
        podcasts: [
          pod('ne', [ep('n1')]),
          pod('fo', [ep('f1'), ep('fold', published: before)]),
        ],
        on: enabledAt,
      );
      h.podcastSettings.seed(h.feed('ne'), never);
      h.stamp('ne', stamped);
      h.stamp('fo', stamped);
      await settle();
      expect(guids(), ['f1']);
    });

    test('turning always on later, with the general setting off, starts '
        'the queue', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('new', published: published)]),
        ],
      );
      await settle();
      expect(h.queue.pending, isEmpty);
      h.stamp('p', stamped);
      h.podcastSettings.seed(h.feed('p'), always);
      await settle();
      expect(guids(), ['new']);
      h.podcastSettings.seed(h.feed('p'), const PodcastPlaybackSettings());
      await settle();
      expect(h.queue.pending, isEmpty);
    });

    test('model not ready with an always podcast (general off): paused '
        'modelNotReady; with nothing wanted: idle', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('new', published: published)]),
        ],
        modelReady: false,
      );
      await settle();
      expect(h.queue.state, isA<AutoTranscriptionIdle>());
      h.stamp('p', stamped);
      h.podcastSettings.seed(h.feed('p'), always);
      await settle();
      expect(
        h.queue.state,
        const AutoTranscriptionPaused(
          AutoTranscriptionPauseReason.modelNotReady,
        ),
      );
      expect(h.queue.pending, isEmpty);
    });
  });

  group('one episode', () {
    test('downloads temporarily, transcribes with the podcast language, then '
        'deletes the audio', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')]),
        ],
        on: enabledAt,
      );
      await settle();
      expect(h.downloads.enqueueCalls, hasLength(1));
      expect(h.downloads.temporaryKeys, {(h.feed('p'), 'a')});
      expect(h.jobs.starts, isEmpty, reason: 'waits for the download');
      final working = h.queue.state as AutoTranscriptionWorking;
      expect(working.episode.episode.guid, 'a');
      expect((working.position, working.length), (1, 1));

      h.finishDownload('p', 'a');
      await settle();
      expect(h.jobs.starts, [
        (h.feed('p'), 'a', TranscriptionModelId.standard, 'es'),
      ]);
      expect(h.downloads.temporaryDeletes, isEmpty, reason: 'still running');

      h.jobDone('p', 'a');
      await settle();
      expect(h.downloads.temporaryDeletes, [(h.feed('p'), 'a')]);
      expect(h.downloads.all, isEmpty);
      expect(h.queue.state, isA<AutoTranscriptionIdle>());
      expect(h.queue.pending, isEmpty);
    });

    test('the app locale is the language when the feed has none', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')], language: null),
        ],
        on: enabledAt,
      );
      await settle();
      h.finishDownload('p', 'a');
      await settle();
      expect(h.jobs.starts.single.$4, 'en');
    });

    test(
      'a failed job also deletes the temporary audio and is not retried',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
        );
        await settle();
        h.finishDownload('p', 'a');
        await settle();
        h.jobs.set(
          h.feed('p'),
          'a',
          const TranscriptionJobState.failed(
            TranscriptionJobFailure.engineFailed,
          ),
        );
        await settle();
        expect(h.downloads.temporaryDeletes, [(h.feed('p'), 'a')]);
        expect(h.jobs.starts, hasLength(1));
        expect(h.downloads.enqueueCalls, hasLength(1));
      },
    );

    test('a failed download is cleaned up and the queue moves on', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a', published: DateTime.utc(2026, 12, 3)), ep('b')]),
        ],
        on: enabledAt,
      );
      await settle();
      h.downloads.seed(
        EpisodeDownload(
          feedUrl: h.feed('p'),
          guid: 'a',
          status: DownloadStatus.failed,
          failure: DownloadFailure.network,
          createdAt: DateTime.utc(2026, 12, 2),
        ),
      );
      await settle();
      expect(h.jobs.starts, isEmpty);
      expect(h.downloads.enqueueCalls.map((c) => c.$2.guid), ['a', 'b']);
    });

    test(
      'an unknown language skips the episode: no download, no job',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')], language: 'xx'),
          ],
          on: enabledAt,
          locale: 'xx',
        );
        await settle();
        // No point downloading what cannot be transcribed.
        expect(h.downloads.enqueueCalls, isEmpty);
        expect(h.jobs.starts, isEmpty);
        expect(h.queue.state, isA<AutoTranscriptionIdle>());
      },
    );
  });

  group('temporary audio', () {
    test('audio the user downloaded before is used and kept', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')]),
        ],
        on: enabledAt,
      );
      h.userDownloaded('p', 'a');
      await settle();
      expect(h.downloads.enqueueCalls, isEmpty);
      expect(h.jobs.starts, hasLength(1));
      h.jobDone('p', 'a');
      await settle();
      expect(h.downloads.temporaryDeletes, isEmpty);
      expect(h.downloads.deleteCalls, isEmpty);
      expect(h.downloads.all, hasLength(1));
    });

    test('a download the user asks for meanwhile is kept', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')]),
        ],
        on: enabledAt,
      );
      await settle();
      expect(h.downloads.temporaryKeys, isNotEmpty);
      // The user taps Download for the same episode.
      final p = pod('p', [ep('a')]);
      await h.downloads.enqueue(p, p.episodes.single);
      h.finishDownload('p', 'a');
      await settle();
      h.jobDone('p', 'a');
      await settle();
      expect(h.downloads.temporaryDeletes, isEmpty);
      expect(h.downloads.all, hasLength(1));
    });

    test(
      'a download another service already started is waited for and kept',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
        );
        h.downloads.seed(
          EpisodeDownload(
            feedUrl: h.feed('p'),
            guid: 'a',
            status: DownloadStatus.downloading,
            createdAt: DateTime.utc(2026, 12, 2),
          ),
        );
        await settle();
        expect(h.jobs.starts, isEmpty);
        h.finishDownload('p', 'a');
        await settle();
        expect(h.jobs.starts, hasLength(1));
        h.jobDone('p', 'a');
        await settle();
        expect(h.downloads.all, hasLength(1));
      },
    );
  });

  group('one at a time', () {
    test('the second episode starts only after the first ends', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a', published: DateTime.utc(2026, 12, 3)), ep('b')]),
        ],
        on: enabledAt,
      );
      await settle();
      expect(h.downloads.enqueueCalls.map((c) => c.$2.guid), ['a']);
      final first = h.queue.state as AutoTranscriptionWorking;
      expect((first.position, first.length), (1, 2));

      h.finishDownload('p', 'a');
      await settle();
      expect(h.downloads.enqueueCalls, hasLength(1));
      h.jobDone('p', 'a');
      await settle();
      expect(h.downloads.enqueueCalls.map((c) => c.$2.guid), ['a', 'b']);
      final second = h.queue.state as AutoTranscriptionWorking;
      expect(second.episode.episode.guid, 'b');
      expect((second.position, second.length), (2, 2));
    });
  });

  group('manual jobs have priority', () {
    test(
      'a running manual job makes the queue wait, then it goes on',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
        );
        // The manual job is already running on another episode.
        h.jobs.set(
          Uri.parse('https://other.example/feed'),
          'm',
          const TranscriptionJobState.running(
            progress: 0.3,
            chunk: 1,
            chunkCount: 3,
          ),
        );
        // Recompute after the job is set.
        h.prefs.set(enabledAt);
        await settle();
        expect(h.downloads.enqueueCalls, isEmpty);
        expect(h.jobs.starts, isEmpty);
        expect(h.queue.state, isA<AutoTranscriptionIdle>());
        expect(h.queue.pending, hasLength(1));

        h.jobs.set(
          Uri.parse('https://other.example/feed'),
          'm',
          const TranscriptionJobState.done(),
        );
        await settle();
        expect(h.downloads.enqueueCalls, hasLength(1));
      },
    );

    test(
      'a manual request waiting for its download makes the queue wait',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
        );
        h.manual.add(true);
        await settle();
        expect(h.downloads.enqueueCalls, isEmpty);
        h.manual.add(false);
        await settle();
        expect(h.downloads.enqueueCalls, hasLength(1));
      },
    );

    test(
      'start answered busy: waits for the other job and tries again',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
        );
        await settle();
        h.jobs.startResult = TranscriptionStart.busy;
        final other = Uri.parse('https://other.example/feed');
        h.jobs.set(
          other,
          'm',
          const TranscriptionJobState.running(
            progress: 0,
            chunk: 0,
            chunkCount: 0,
          ),
        );
        h.finishDownload('p', 'a');
        await settle();
        expect(h.jobs.starts, hasLength(1));
        expect(h.jobs.cancels, isEmpty);
        h.jobs.startResult = TranscriptionStart.started;
        h.jobs.set(other, 'm', const TranscriptionJobState.done());
        await settle();
        expect(h.jobs.starts, hasLength(2));
      },
    );
  });

  group('pauses', () {
    test('quota full: paused with the reason, nothing starts; resumes when cleared', () async {
      h = Harness(
        podcasts: [
          pod('p', [ep('a')]),
        ],
        on: enabledAt,
      );
      h.transcripts.setQuotaFull(true);
      await settle();
      // Whatever began before the flag may finish; nothing may start.
      expect(h.queue.state, isA<AutoTranscriptionPaused>());
      expect(
        (h.queue.state as AutoTranscriptionPaused).reason,
        AutoTranscriptionPauseReason.quotaFull,
      );
      expect(h.queue.pending, hasLength(1));
      expect(h.downloads.enqueueCalls, isEmpty);

      h.transcripts.setQuotaFull(false);
      await settle();
      expect(h.downloads.enqueueCalls, hasLength(1));
      expect(h.queue.state, isA<AutoTranscriptionWorking>());
    });

    test(
      'not signed in: paused with the reason; resumes when signed in',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
          account: const SignedOut(),
        );
        await settle();
        expect(
          (h.queue.state as AutoTranscriptionPaused).reason,
          AutoTranscriptionPauseReason.notSignedIn,
        );
        expect(h.downloads.enqueueCalls, isEmpty);

        h.accounts.emit(const SignedIn(email: 'a@b.c'));
        await settle();
        expect(h.downloads.enqueueCalls, hasLength(1));
      },
    );

    test(
      'an episode in progress when the quota fills finishes; the next waits',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a', published: DateTime.utc(2026, 12, 3)), ep('b')]),
          ],
          on: enabledAt,
        );
        await settle();
        h.finishDownload('p', 'a');
        await settle();
        h.transcripts.setQuotaFull(true);
        await settle();
        expect(h.queue.state, isA<AutoTranscriptionWorking>());
        h.jobDone('p', 'a');
        await settle();
        expect(h.downloads.temporaryDeletes, [(h.feed('p'), 'a')]);
        expect(h.downloads.enqueueCalls, hasLength(1));
        expect(
          (h.queue.state as AutoTranscriptionPaused).reason,
          AutoTranscriptionPauseReason.quotaFull,
        );
      },
    );
  });

  group('low battery (D50)', () {
    Harness oneEpisode({bool low = true}) {
      final harness = Harness(
        podcasts: [
          pod('p', [
            ep('a'),
            ep('b', published: DateTime.utc(2026, 12, 1, 12)),
          ]),
        ],
        on: enabledAt,
      );
      harness.battery.set(low);
      return harness;
    }

    test('S2: while low nothing starts, the status says why; it resumes by '
        'itself when the condition clears', () async {
      h = oneEpisode();
      await settle();
      expect(
        (h.queue.state as AutoTranscriptionPaused).reason,
        AutoTranscriptionPauseReason.lowBattery,
      );
      expect(h.queue.pending, hasLength(2));
      expect(h.downloads.enqueueCalls, isEmpty);
      expect(h.jobs.starts, isEmpty);

      h.battery.set(false);
      await settle();
      expect(h.downloads.enqueueCalls, hasLength(1));
      expect(h.queue.state, isA<AutoTranscriptionWorking>());
    });

    test('S2: already low when the queue starts: nothing starts', () async {
      final low = FakeLowBatteryStatus(true);
      expect(await low.watch().first, isTrue);
      h = oneEpisode(low: true);
      await settle();
      expect(h.downloads.enqueueCalls, isEmpty);
    });

    test('S2: an episode already running finishes (a job cannot be paused '
        'and resumed without losing its chunks); the next one waits for '
        'the battery', () async {
      h = oneEpisode(low: false);
      await settle();
      h.finishDownload('p', 'a');
      await settle();
      expect(h.queue.state, isA<AutoTranscriptionWorking>());

      h.battery.set(true);
      await settle();
      expect(h.queue.state, isA<AutoTranscriptionWorking>());
      expect(h.jobs.cancels, isEmpty);

      h.jobDone('p', 'a');
      await settle();
      expect(h.downloads.enqueueCalls, hasLength(1));
      expect(
        (h.queue.state as AutoTranscriptionPaused).reason,
        AutoTranscriptionPauseReason.lowBattery,
      );
      expect(h.queue.pending, hasLength(1));

      h.battery.set(false);
      await settle();
      expect(h.downloads.enqueueCalls, hasLength(2));
    });

    test('S2: nothing pending while low is idle, not paused', () async {
      h = Harness(podcasts: [pod('p', [])], on: enabledAt);
      h.battery.set(true);
      await settle();
      expect(h.queue.state, isA<AutoTranscriptionIdle>());
    });

    test('S3: a transcription the user asks for runs while low, and the '
        'queue neither cancels nor waits on it', () async {
      h = oneEpisode();
      await settle();
      final episode = ep('manual');
      final result = await h.jobs.start(
        h.feed('p'),
        episode,
        modelId: TranscriptionModelId.standard,
        language: 'es',
      );
      await settle();
      expect(result, TranscriptionStart.started);
      expect(h.jobs.stateOf(h.feed('p'), 'manual').isActive, isTrue);
      expect(h.jobs.cancels, isEmpty);
      expect(h.downloads.enqueueCalls, isEmpty);
    });

    test(
      'the other pause reasons keep their priority over the battery',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
          account: const SignedOut(),
        );
        h.battery.set(true);
        await settle();
        expect(
          (h.queue.state as AutoTranscriptionPaused).reason,
          AutoTranscriptionPauseReason.notSignedIn,
        );
        h.accounts.emit(const SignedIn(email: 'a@b.c'));
        h.transcripts.setQuotaFull(true);
        await settle();
        expect(
          (h.queue.state as AutoTranscriptionPaused).reason,
          AutoTranscriptionPauseReason.quotaFull,
        );
        h.transcripts.setQuotaFull(false);
        await settle();
        expect(
          (h.queue.state as AutoTranscriptionPaused).reason,
          AutoTranscriptionPauseReason.lowBattery,
        );
      },
    );
  });

  group('turning it off', () {
    test(
      'mid-episode: the job is cancelled and the temporary audio deleted',
      () async {
        h = Harness(
          podcasts: [
            pod('p', [ep('a')]),
          ],
          on: enabledAt,
        );
        await settle();
        h.finishDownload('p', 'a');
        await settle();
        h.prefs.set(null);
        await settle();
        expect(h.jobs.cancels, [(h.feed('p'), 'a')]);
        expect(h.downloads.temporaryDeletes, [(h.feed('p'), 'a')]);
        expect(h.queue.state, isA<AutoTranscriptionIdle>());
        expect(h.queue.pending, isEmpty);
      },
    );
  });
}
