import 'dart:async';

import 'package:blackholecast/domain/announcements.dart';

/// The announcements of a test server: [fetch] answers [list] (or throws
/// [error], or never completes with [hang]) and records every query.
class FakeAnnouncementsApi implements AnnouncementsApi {
  FakeAnnouncementsApi([this.list = const []]);

  List<AppAnnouncement> list;
  Object? error;
  bool hang = false;

  /// When true each [fetch] waits on its own completer in [pending].
  bool manual = false;
  final pending = <Completer<List<AppAnnouncement>>>[];
  final queries = <({String? platform, int? build, String? lang})>[];

  @override
  bool get configured => true;

  @override
  Future<List<AppAnnouncement>> fetch({
    String? platform,
    int? build,
    String? lang,
  }) {
    queries.add((platform: platform, build: build, lang: lang));
    if (manual) {
      final c = Completer<List<AppAnnouncement>>();
      pending.add(c);
      return c.future;
    }
    if (hang) return Completer<List<AppAnnouncement>>().future;
    final error = this.error;
    if (error != null) return Future.error(error);
    return Future.value(list);
  }
}

class MemoryAnnouncementsStore implements AnnouncementsStore {
  MemoryAnnouncementsStore({
    List<AppAnnouncement> list = const [],
    Map<String, DateTime> dismissed = const {},
  }) : list = [...list],
       dismissed = {...dismissed};

  List<AppAnnouncement> list;
  Map<String, DateTime> dismissed;

  @override
  Future<List<AppAnnouncement>> readList() async => [...list];

  @override
  Future<void> writeList(List<AppAnnouncement> list) async =>
      this.list = [...list];

  @override
  Future<Map<String, DateTime>> readDismissed() async => {...dismissed};

  @override
  Future<void> writeDismissed(Map<String, DateTime> ids) async =>
      dismissed = {...ids};
}

AppAnnouncement announcementOf(
  String id, {
  String kind = 'info',
  bool critical = false,
  String? title,
  String body = 'Body text',
  String? link,
  DateTime? startsAt,
  DateTime? endsAt,
}) => AppAnnouncement(
  id: id,
  kind: AnnouncementKind.parse(kind),
  critical: critical,
  title: title ?? 'Title $id',
  body: body,
  link: link,
  startsAt: startsAt ?? DateTime.utc(2026, 5, 1),
  endsAt: endsAt ?? DateTime.utc(2026, 6, 1),
);
