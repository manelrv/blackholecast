import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/announcements/server_announcements_api.dart';
import '../data/announcements/settings_announcements_store.dart';
import '../domain/announcements.dart';
import 'providers.dart';

/// Our server's announcements (`BLACKHOLECAST_API_URL`); without one nothing
/// is fetched.
final announcementsApiProvider = Provider<AnnouncementsApi>((ref) {
  final server = Uri.tryParse(searchApiUrl.trim());
  if (server == null || server.host.isEmpty) {
    return const UnconfiguredAnnouncementsApi();
  }
  return ServerAnnouncementsApi(
    baseUrl: server,
    client: ref.watch(httpClientProvider),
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

  /// The ids the user closed.
  final Set<String> dismissed;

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
      if (!a.critical && !dismissed.contains(a.id)) a,
  ];
}

/// Fetches and keeps the announcements (S6): never awaited by startup or a
/// screen, any failure silent, no retry (the next try is the next open or
/// resume).
class AnnouncementsController extends Notifier<AnnouncementsState> {
  Future<void>? _loaded;

  @override
  AnnouncementsState build() {
    if (ref.watch(announcementsApiProvider).configured) {
      _loaded = _load();
    }
    return const AnnouncementsState();
  }

  AnnouncementsStore get _store => ref.read(announcementsStoreProvider);

  Future<void> _load() async {
    try {
      final list = await _store.readList();
      final dismissed = await _store.readDismissed();
      // A fetch that finished first already has the newer list.
      state = AnnouncementsState(
        list: state.fresh ? state.list : list,
        dismissed: {...dismissed, ...state.dismissed},
        fresh: state.fresh,
      );
    } on Object {
      // The device copy is a convenience; nothing to tell.
    }
  }

  /// Asks the server for the list, in the background. Completes normally
  /// whatever happens; callers do not await it.
  Future<void> refresh({String? lang}) async {
    final api = ref.read(announcementsApiProvider);
    if (!api.configured) return;
    try {
      await _loaded;
      final list = await api.fetch(
        platform: announcementPlatformName(defaultTargetPlatform.name),
        build: appBuild,
        lang: lang,
      );
      // The server returns what is current: a closed id it no longer
      // returns is over, so it is forgotten.
      final ids = {for (final a in list) a.id};
      final before = state.dismissed;
      final dismissed = {
        for (final id in before)
          if (ids.contains(id)) id,
      };
      state = AnnouncementsState(list: list, dismissed: dismissed, fresh: true);
      await _store.writeList(list);
      if (dismissed.length != before.length) {
        await _store.writeDismissed(dismissed);
      }
    } on Object {
      // S6: no error, spinner or retry; the copy on the device stays.
    }
  }

  /// The user closed the card [id]: it never shows again on this device.
  Future<void> dismiss(String id) async {
    final dismissed = {...state.dismissed, id};
    state = AnnouncementsState(
      list: state.list,
      dismissed: dismissed,
      fresh: state.fresh,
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
