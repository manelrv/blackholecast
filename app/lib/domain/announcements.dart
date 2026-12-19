/// Announcements from our server (D53, `odd/tasks/announcements.md`): scheduled
/// maintenance, an outage, a new feature, "update the app". Pure Dart.
///
/// The feature must never block the app (S6): every failure is silent and
/// the last good list stays on the device.
library;

/// What an announcement is about. The server's `kind` is an open string; one
/// this app does not know is [info], so a new kind never breaks an old app.
enum AnnouncementKind {
  maintenance,
  outage,
  feature,
  update,
  info;

  static AnnouncementKind parse(String? value) {
    for (final kind in values) {
      if (kind.name == value) return kind;
    }
    return info;
  }
}

class AppAnnouncement {
  const AppAnnouncement({
    required this.id,
    required this.kind,
    required this.critical,
    required this.title,
    required this.body,
    required this.startsAt,
    required this.endsAt,
    this.link,
  });

  factory AppAnnouncement.fromJson(Map<String, Object?> json) =>
      AppAnnouncement(
        id: json['id']! as String,
        kind: AnnouncementKind.parse(json['kind'] as String?),
        critical: json['critical']! as bool,
        title: json['title']! as String,
        body: json['body']! as String,
        link: json['link'] as String?,
        startsAt: DateTime.parse(json['startsAt']! as String),
        endsAt: DateTime.parse(json['endsAt']! as String),
      );

  /// Stable slug; what the device stores when the user closes the card.
  final String id;
  final AnnouncementKind kind;

  /// A banner that cannot be closed, instead of a card.
  final bool critical;
  final String title;
  final String body;

  /// An https page with more information.
  final String? link;
  final DateTime startsAt;
  final DateTime endsAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'critical': critical,
    'title': title,
    'body': body,
    'link': link,
    'startsAt': startsAt.toUtc().toIso8601String(),
    'endsAt': endsAt.toUtc().toIso8601String(),
  };

  /// `startsAt <= now < endsAt`, the server's rule.
  bool isCurrent(DateTime now) =>
      !startsAt.isAfter(now) && now.isBefore(endsAt);
}

/// Our server's announcements.
abstract interface class AnnouncementsApi {
  /// False when this build has no server: nothing is fetched or read.
  bool get configured;

  /// The announcements current for this app. Throws on any failure; the
  /// caller ignores it (S6).
  Future<List<AppAnnouncement>> fetch({
    String? platform,
    int? build,
    String? lang,
  });
}

/// No server in this build.
class UnconfiguredAnnouncementsApi implements AnnouncementsApi {
  const UnconfiguredAnnouncementsApi();

  @override
  bool get configured => false;

  @override
  Future<List<AppAnnouncement>> fetch({
    String? platform,
    int? build,
    String? lang,
  }) async => throw StateError('no server');
}

/// What stays on the device: the last good list and the ids the user closed,
/// each with the end of its announcement (so it is forgotten only once that
/// end has passed). Neither is synced (S1).
abstract interface class AnnouncementsStore {
  Future<List<AppAnnouncement>> readList();
  Future<void> writeList(List<AppAnnouncement> list);
  Future<Map<String, DateTime>> readDismissed();
  Future<void> writeDismissed(Map<String, DateTime> ids);
}

/// The platform name the server filters by (from a `TargetPlatform` name);
/// null where the server has none.
String? announcementPlatformName(String targetPlatformName) =>
    switch (targetPlatformName) {
      'iOS' => 'ios',
      'android' => 'android',
      'macOS' => 'macos',
      'windows' => 'windows',
      'linux' => 'linux',
      _ => null,
    };
