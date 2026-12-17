// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_changes_result.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncChangesResult _$SyncChangesResultFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'subscriptions',
      'episode_states',
      'queue',
      'settings',
    ],
    disallowNullValues: const [
      'subscriptions',
      'episode_states',
      'settings',
      'podcast_settings',
      'history',
      'listening_stats',
      'episode_archive',
      'smart_list',
      'bookmark',
      'folder',
      'podcast_folder',
      'episode_sort',
      'radio_favourite',
      'generated_transcript',
    ],
  );
  return SyncChangesResult(
    subscriptions: (json['subscriptions'] as List<dynamic>)
        .map((e) => SyncSubscription.fromJson(e as Map<String, dynamic>))
        .toList(),
    episodeStates: (json['episode_states'] as List<dynamic>)
        .map((e) => SyncEpisodeState.fromJson(e as Map<String, dynamic>))
        .toList(),
    queue: json['queue'] == null
        ? null
        : SyncQueue.fromJson(json['queue'] as Map<String, dynamic>),
    settings: (json['settings'] as List<dynamic>)
        .map((e) => SyncSetting.fromJson(e as Map<String, dynamic>))
        .toList(),
    podcastSettings: (json['podcast_settings'] as List<dynamic>?)
        ?.map((e) => SyncPodcastSettings.fromJson(e as Map<String, dynamic>))
        .toList(),
    history: (json['history'] as List<dynamic>?)
        ?.map((e) => SyncHistory.fromJson(e as Map<String, dynamic>))
        .toList(),
    listeningStats: (json['listening_stats'] as List<dynamic>?)
        ?.map((e) => SyncListeningStat.fromJson(e as Map<String, dynamic>))
        .toList(),
    episodeArchive: (json['episode_archive'] as List<dynamic>?)
        ?.map((e) => SyncEpisodeArchive.fromJson(e as Map<String, dynamic>))
        .toList(),
    smartList: (json['smart_list'] as List<dynamic>?)
        ?.map((e) => SyncSmartList.fromJson(e as Map<String, dynamic>))
        .toList(),
    bookmark: (json['bookmark'] as List<dynamic>?)
        ?.map((e) => SyncBookmark.fromJson(e as Map<String, dynamic>))
        .toList(),
    folder: (json['folder'] as List<dynamic>?)
        ?.map((e) => SyncFolder.fromJson(e as Map<String, dynamic>))
        .toList(),
    podcastFolder: (json['podcast_folder'] as List<dynamic>?)
        ?.map((e) => SyncPodcastFolder.fromJson(e as Map<String, dynamic>))
        .toList(),
    episodeSort: (json['episode_sort'] as List<dynamic>?)
        ?.map((e) => SyncEpisodeSort.fromJson(e as Map<String, dynamic>))
        .toList(),
    radioFavourite: (json['radio_favourite'] as List<dynamic>?)
        ?.map((e) => SyncRadioFavourite.fromJson(e as Map<String, dynamic>))
        .toList(),
    generatedTranscript: (json['generated_transcript'] as List<dynamic>?)
        ?.map(
          (e) => SyncGeneratedTranscript.fromJson(e as Map<String, dynamic>),
        )
        .toList(),
    additionalProperties:
        SyncChangesResult._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncChangesResult._readExtras(
            SyncChangesResult._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncChangesResultToJson(
  SyncChangesResult instance,
) => <String, dynamic>{
  'subscriptions': instance.subscriptions.map((e) => e.toJson()).toList(),
  'episode_states': instance.episodeStates.map((e) => e.toJson()).toList(),
  'queue': instance.queue?.toJson(),
  'settings': instance.settings.map((e) => e.toJson()).toList(),
  'podcast_settings': ?instance.podcastSettings
      ?.map((e) => e.toJson())
      .toList(),
  'history': ?instance.history?.map((e) => e.toJson()).toList(),
  'listening_stats': ?instance.listeningStats?.map((e) => e.toJson()).toList(),
  'episode_archive': ?instance.episodeArchive?.map((e) => e.toJson()).toList(),
  'smart_list': ?instance.smartList?.map((e) => e.toJson()).toList(),
  'bookmark': ?instance.bookmark?.map((e) => e.toJson()).toList(),
  'folder': ?instance.folder?.map((e) => e.toJson()).toList(),
  'podcast_folder': ?instance.podcastFolder?.map((e) => e.toJson()).toList(),
  'episode_sort': ?instance.episodeSort?.map((e) => e.toJson()).toList(),
  'radio_favourite': ?instance.radioFavourite?.map((e) => e.toJson()).toList(),
  'generated_transcript': ?instance.generatedTranscript
      ?.map((e) => e.toJson())
      .toList(),
};
