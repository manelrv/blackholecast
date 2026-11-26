// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'submit_podcast_request.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SubmitPodcastRequest _$SubmitPodcastRequestFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const ['feed_url'],
    disallowNullValues: const ['feed_url'],
  );
  return SubmitPodcastRequest(
    feedUrl: json['feed_url'] as String,
    additionalProperties:
        SubmitPodcastRequest._extras(json, 'additionalProperties') == null
        ? const {}
        : SubmitPodcastRequest._readExtras(
            SubmitPodcastRequest._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SubmitPodcastRequestToJson(
  SubmitPodcastRequest instance,
) => <String, dynamic>{'feed_url': instance.feedUrl};
