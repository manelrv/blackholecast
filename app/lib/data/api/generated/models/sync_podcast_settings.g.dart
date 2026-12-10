// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_podcast_settings.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncPodcastSettings _$SyncPodcastSettingsFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'feed_url',
      'speed',
      'skip_intro_seconds',
      'skip_outro_seconds',
      'episode_sort',
      'updated_at',
      'device_id',
    ],
    disallowNullValues: const [
      'feed_url',
      'skip_intro_seconds',
      'skip_outro_seconds',
      'updated_at',
      'device_id',
    ],
  );
  return SyncPodcastSettings(
    feedUrl: json['feed_url'] as String,
    speed: json['speed'] as num?,
    skipIntroSeconds: SyncPodcastSettings._read_skipIntroSeconds(
      json['skip_intro_seconds'],
    ),
    skipOutroSeconds: SyncPodcastSettings._read_skipOutroSeconds(
      json['skip_outro_seconds'],
    ),
    trimLevel: SyncPodcastSettings._read_trimLevel(json['trim_level']),
    voiceBoost: json['voice_boost'] as bool?,
    skipSponsorChapters: json['skip_sponsor_chapters'] as bool?,
    autoTranscribe: SyncPodcastSettings._read_autoTranscribe(
      json['auto_transcribe'],
    ),
    episodeSort: SyncPodcastSettings._read_episodeSort(json['episode_sort']),
    updatedAt: SyncPodcastSettings._read_updatedAt(json['updated_at']),
    deviceId: json['device_id'] as String,
    additionalProperties:
        SyncPodcastSettings._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncPodcastSettings._readExtras(
            SyncPodcastSettings._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncPodcastSettingsToJson(
  SyncPodcastSettings instance,
) => <String, dynamic>{
  'feed_url': instance.feedUrl,
  'speed': instance.speed,
  'skip_intro_seconds': ?SyncPodcastSettings._write_skipIntroSeconds(
    instance.skipIntroSeconds,
  ),
  'skip_outro_seconds': ?SyncPodcastSettings._write_skipOutroSeconds(
    instance.skipOutroSeconds,
  ),
  'trim_level': ?SyncPodcastSettings._write_trimLevel(instance.trimLevel),
  'voice_boost': ?instance.voiceBoost,
  'skip_sponsor_chapters': ?instance.skipSponsorChapters,
  'auto_transcribe': ?SyncPodcastSettings._write_autoTranscribe(
    instance.autoTranscribe,
  ),
  'episode_sort': SyncPodcastSettings._write_episodeSort(instance.episodeSort),
  'updated_at': ?SyncPodcastSettings._write_updatedAt(instance.updatedAt),
  'device_id': instance.deviceId,
};
