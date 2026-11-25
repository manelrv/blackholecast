// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'sync_smart_list_definition.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SyncSmartListDefinition _$SyncSmartListDefinitionFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    requiredKeys: const [
      'podcasts',
      'states',
      'downloaded_only',
      'include_archived',
      'min_minutes',
      'max_minutes',
      'published_within_days',
      'include_words',
      'exclude_words',
      'sort',
      'limit',
      'auto_download',
      'keep',
      'notify_new',
    ],
    disallowNullValues: const [
      'states',
      'downloaded_only',
      'include_archived',
      'include_words',
      'exclude_words',
      'sort',
      'auto_download',
      'notify_new',
      'folders',
    ],
  );
  return SyncSmartListDefinition(
    podcasts: (json['podcasts'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    states: SyncSmartListDefinition._read_states(json['states']),
    downloadedOnly: json['downloaded_only'] as bool,
    includeArchived: json['include_archived'] as bool,
    minMinutes: SyncSmartListDefinition._read_minMinutes(json['min_minutes']),
    maxMinutes: SyncSmartListDefinition._read_maxMinutes(json['max_minutes']),
    publishedWithinDays: SyncSmartListDefinition._read_publishedWithinDays(
      json['published_within_days'],
    ),
    includeWords: (json['include_words'] as List<dynamic>)
        .map((e) => e as String)
        .toList(),
    excludeWords: (json['exclude_words'] as List<dynamic>)
        .map((e) => e as String)
        .toList(),
    sort: SyncSmartListDefinition._read_sort(json['sort']),
    limit: SyncSmartListDefinition._read_limit(json['limit']),
    autoDownload: json['auto_download'] as bool,
    keep: SyncSmartListDefinition._read_keep(json['keep']),
    notifyNew: json['notify_new'] as bool,
    folders: (json['folders'] as List<dynamic>?)
        ?.map((e) => e as String)
        .toList(),
    additionalProperties:
        SyncSmartListDefinition._extras(json, 'additionalProperties') == null
        ? const {}
        : SyncSmartListDefinition._readExtras(
            SyncSmartListDefinition._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SyncSmartListDefinitionToJson(
  SyncSmartListDefinition instance,
) => <String, dynamic>{
  'podcasts': instance.podcasts,
  'states': ?SyncSmartListDefinition._write_states(instance.states),
  'downloaded_only': instance.downloadedOnly,
  'include_archived': instance.includeArchived,
  'min_minutes': SyncSmartListDefinition._write_minMinutes(instance.minMinutes),
  'max_minutes': SyncSmartListDefinition._write_maxMinutes(instance.maxMinutes),
  'published_within_days': SyncSmartListDefinition._write_publishedWithinDays(
    instance.publishedWithinDays,
  ),
  'include_words': instance.includeWords,
  'exclude_words': instance.excludeWords,
  'sort': ?SyncSmartListDefinition._write_sort(instance.sort),
  'limit': SyncSmartListDefinition._write_limit(instance.limit),
  'auto_download': instance.autoDownload,
  'keep': SyncSmartListDefinition._write_keep(instance.keep),
  'notify_new': instance.notifyNew,
  'folders': ?instance.folders,
};
