// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'token_response.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

TokenResponse _$TokenResponseFromJson(Map<String, dynamic> json) {
  $checkKeys(
    json,
    requiredKeys: const [
      'access_token',
      'access_expires_at',
      'refresh_token',
      'user',
    ],
    disallowNullValues: const [
      'access_token',
      'access_expires_at',
      'refresh_token',
      'user',
    ],
  );
  return TokenResponse(
    accessToken: json['access_token'] as String,
    accessExpiresAt: TokenResponse._read_accessExpiresAt(
      json['access_expires_at'],
    ),
    refreshToken: json['refresh_token'] as String,
    user: Account.fromJson(json['user'] as Map<String, dynamic>),
    additionalProperties:
        TokenResponse._extras(json, 'additionalProperties') == null
        ? const {}
        : TokenResponse._readExtras(
            TokenResponse._extras(json, 'additionalProperties'),
          ),
  );
}

Map<String, dynamic> _$TokenResponseToJson(TokenResponse instance) =>
    <String, dynamic>{
      'access_token': instance.accessToken,
      'access_expires_at': ?TokenResponse._write_accessExpiresAt(
        instance.accessExpiresAt,
      ),
      'refresh_token': instance.refreshToken,
      'user': instance.user.toJson(),
    };
