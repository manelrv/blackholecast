import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/announcements/server_announcements_api.dart';
import '../data/announcements/settings_announcements_store.dart';
import '../domain/announcements.dart';
import 'providers.dart';
import 'update_required.dart';

/// Our server's announcements (`BLACKHOLECAST_API_URL`); without one nothing
/// is fetched.
final announcementsApiProvider = Provider<AnnouncementsApi>((ref) {
  final server = Uri.tryParse(searchApiUrl.trim());
  if (server == null || server.host.isEmpty) {
    return const UnconfiguredAnnouncementsApi();
  }
  return ServerAnnouncementsApi(
    baseUrl: server,
    client: ref.watch(apiHttpClientProvider),
    userAgent: userAgent,
    appToken: searchAppToken,
  );
});

/// The device copy (the `settings` table, no schema change).
final announcementsStoreProvider = Provider<AnnouncementsStore>(
  (ref) => SettingsAnnouncementsStore(ref.watch(databaseProvider)),
);

/// What the controller holds.
class AnnouncementsState {
  const AnnouncementsState({
    this.list = const [],
    this.dismissed = const {},
    this.fresh = false,
  });

  /// The last list: the server's this run ([fresh]) or the device copy.
  final List<AppAnnouncement> list;

  /// The ids the user closed, each with the end of its announcement: a
  /// response that leaves an id out (another language or filter) does not
  /// undo the closing, only the end passing does.
  final Map<String, DateTime> dismissed;

  /// [list] came from the server in this run.
  final bool fresh;

  /// What shows at [now]. The device copy is held to its whole window by the
  /// device clock; the server's list was current when sent, so only its end
  /// is checked (a wrong device clock never hides what the server just said).
  /// Critical first, as the server sorts them.
  List<AppAnnouncement> visibleAt(DateTime now) => [
    for (final a in list)
      if (fresh ? now.isBefore(a.endsAt) : a.isCurrent(now)) a,
  ];

  /// The banners, which cannot be closed.
  List<AppAnnouncement> criticalAt(DateTime now) => [
    for (final a in visibleAt(now))
      if (a.critical) a,
  ];

  /// The cards of Home: not critical and not closed.
  List<AppAnnouncement> cardsAt(DateTime now) => [
    for (final a in visibleAt(now))
      if (!a.critical && !dismissed.containsKey(a.id)) a,
  ];

  /// The nearest moment after [now] at which what shows changes: an end, and
  /// for the device copy also a start.
  DateTime? nextChangeAfter(DateTime now) {
    DateTime? next;
    void consider(DateTime t) {
      if (t.isAfter(now) && (next == null || t.isBefore(next!))) next = t;
    }

    for (final a in list) {
      consider(a.endsAt);
      if (!fresh) consider(a.startsAt);
    }
    return next;
  }
}

/// Fetches and keeps the announcements (S6): never awaited by startup or a
/// screen, any failure silent, no retry (the next try is the next open or
/// resume).
class AnnouncementsController extends Notifier<AnnouncementsState> {
  Future<void>? _loaded;
  Timer? _timer;
  int _asked = 0;
  int _applied = 0;

  @override
  AnnouncementsState build() {
    ref.onDispose(() => _timer?.cancel());
    try {
      if (ref.watch(announcementsApiProvider).configured) {
        _loaded = _load();
      }
    } on Object {
      // A setup failure of the api is the same as no server (S6).
    }
    return const AnnouncementsState();
  }

  AnnouncementsStore get _store => ref.read(announcementsStoreProvider);

  DateTime get _now => ref.read(homeClockProvider)();

  /// Sets the state and wakes the views at the next start or end, so an idle
  /// screen drops a notice when its window closes (S1).
  void _set(AnnouncementsState next) {
    state = next;
    _timer?.cancel();
    _timer = null;
    try {
      final now = _now;
      final at = next.nextChangeAfter(now);
      if (at == null) return;
      _timer = Timer(
        at.difference(now),
        () => _set(
          AnnouncementsState(
            list: state.list,
            dismissed: state.dismissed,
            fresh: state.fresh,
          ),
        ),
      );
    } on Object {
      // No clock, no wake-up: the next resume renews the view.
    }
  }

  Future<void> _load() async {
    try {
      final list = await _store.readList();
      final dismissed = await _store.readDismissed();
      // A fetch that finished first already has the newer list.
      _set(
        AnnouncementsState(
          list: state.fresh ? state.list : list,
          dismissed: {...dismissed, ...state.dismissed},
          fresh: state.fresh,
        ),
      );
    } on Object {
      // The device copy is a convenience; nothing to tell.
    }
  }

  /// Asks the server for the list, in the background. Completes normally
  /// whatever happens; callers do not await it.
  Future<void> refresh({String? lang}) async {
    try {
      final api = ref.read(announcementsApiProvider);
      if (!api.configured) return;
      await _loaded;
      final ticket = ++_asked;
      final list = await api.fetch(
        platform: announcementPlatformName(defaultTargetPlatform.name),
        build: appBuild,
        lang: lang,
      );
      // Two asks can overlap (open and resume): an answer that finishes after
      // a later ask's is older and must not replace it, on screen or on the
      // device.
      if (ticket < _applied) return;
      _applied = ticket;
      // A closed id is forgotten once its end has passed, not because one
      // response leaves it out; a returned id carries its current end.
      final now = _now;
      final ends = {for (final a in list) a.id: a.endsAt};
      final before = state.dismissed;
      final dismissed = {
        for (final e in before.entries)
          if ((ends[e.key] ?? e.value).isAfter(now))
            e.key: ends[e.key] ?? e.value,
      };
      _set(AnnouncementsState(list: list, dismissed: dismissed, fresh: true));
      await _store.writeList(list);
      if (!_sameDismissed(before, dismissed)) {
        await _store.writeDismissed(dismissed);
      }
    } on Object {
      // S6: no error, spinner or retry; the copy on the device stays.
    }
  }

  static bool _sameDismissed(
    Map<String, DateTime> a,
    Map<String, DateTime> b,
  ) =>
      a.length == b.length &&
      a.entries.every((e) => b[e.key]?.isAtSameMomentAs(e.value) ?? false);

  /// The user closed the card [id]: it never shows again on this device.
  Future<void> dismiss(String id) async {
    final ends = [
      for (final a in state.list)
        if (a.id == id) a.endsAt,
    ];
    if (ends.isEmpty) return;
    final dismissed = {...state.dismissed, id: ends.first};
    _set(
      AnnouncementsState(
        list: state.list,
        dismissed: dismissed,
        fresh: state.fresh,
      ),
    );
    try {
      await _store.writeDismissed(dismissed);
    } on Object {
      // Closed for this run at least.
    }
  }
}

final announcementsControllerProvider =
    NotifierProvider<AnnouncementsController, AnnouncementsState>(
      AnnouncementsController.new,
    );
