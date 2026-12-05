/// The block status file (S3 of `odd/tasks/laliga-block-notice.md`): when
/// Spanish ISPs block the shared Cloudflare addresses of the server during a
/// LaLiga match, the app can say so instead of a plain "couldn't sync".
///
/// Pure Dart: the fetch lives in `data/network/block_status_source.dart`.
library;

import 'dart:convert';

/// A block the status file reports: the ISPs it affects, by display name
/// (empty when the file names none).
class BlockNotice {
  const BlockNotice(this.isps);

  final List<String> isps;

  @override
  bool operator ==(Object other) =>
      other is BlockNotice &&
      other.isps.length == isps.length &&
      Iterable<int>.generate(isps.length)
          .every((i) => other.isps[i] == isps[i]);

  @override
  int get hashCode => Object.hashAll(isps);

  @override
  String toString() => 'BlockNotice($isps)';
}

/// Whether a block is known right now. Never throws: an unreachable, stale or
/// unreadable source is "unknown", answered as null (no block).
abstract interface class BlockStatusSource {
  Future<BlockNotice?> current();
}

/// The oldest `checkedAt` the app still trusts.
const blockStatusMaxAge = Duration(minutes: 30);

/// The notice of the status file [body], or null unless it is trusted:
/// `schema` 1, `blocked` true and `checkedAt` at most [blockStatusMaxAge]
/// before [now]. Anything else (malformed, stale, other schema) is null.
BlockNotice? parseBlockStatus(String body, DateTime now) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } on FormatException {
    return null;
  }
  if (json is! Map<String, Object?>) return null;
  if (json['schema'] != 1 || json['blocked'] != true) return null;
  final checkedAt = json['checkedAt'];
  if (checkedAt is! String) return null;
  final checked = DateTime.tryParse(checkedAt);
  if (checked == null || now.difference(checked) > blockStatusMaxAge) {
    return null;
  }
  final isps = json['isps'];
  return BlockNotice([
    if (isps is List)
      for (final name in isps)
        if (name is String && name.isNotEmpty) _ispNames[name] ?? name,
  ]);
}

/// hayahora's ISP names that read differently on screen.
const _ispNames = {'Masmovil': 'MásMóvil'};

/// The page that explains the block, in the UI language (S3).
String blockInfoUrl(String languageCode) => switch (languageCode) {
  'es' => 'https://blackholecast.com/es/bloqueos/',
  'ca' => 'https://blackholecast.com/ca/bloquejos/',
  _ => 'https://blackholecast.com/blocks/',
};
