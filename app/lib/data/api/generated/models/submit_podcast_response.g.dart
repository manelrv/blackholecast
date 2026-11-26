// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'submit_podcast_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

SubmitPodcastResponse _$SubmitPodcastResponseFromJson(
  Map<String, dynamic> json,
) {
  $checkKeys(
    json,
    requiredKeys: const ['status'],
    disallowNullValues: const ['status'],
  );
  return SubmitPodcastResponse(
    status: SubmitPodcastResponse._read_status(json['status']),
    additionalProperties:
        SubmitPodcastResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : SubmitPodcastResponse._readExtras(
            SubmitPodcastResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$SubmitPodcastResponseToJson(
  SubmitPodcastResponse instance,
) => <String, dynamic>{
  'status': ?SubmitPodcastResponse._write_status(instance.status),
};
