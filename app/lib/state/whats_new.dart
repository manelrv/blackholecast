import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/app_info.dart';
import '../data/database/app_database.dart';
import '../data/database/sync_keys.dart';
import '../domain/whats_new.dart';

/// The last build whose what's-new was handled, on this device only.
abstract interface class WhatsNewRepository {
  Future<int?> lastBuild();

  Future<void> record(int build);
}

/// [WhatsNewRepository] held in memory.
class InMemoryWhatsNewRepository implements WhatsNewRepository {
  InMemoryWhatsNewRepository({this._last});

  int? _last;

  @override
  Future<int?> lastBuild() async => _last;

  @override
  Future<void> record(int build) async => _last = build;
}

/// The build in the device's settings table ([LocalSettings.whatsNewBuild]):
/// no sync, no outbox entry.
class SettingsWhatsNewRepository implements WhatsNewRepository {
  SettingsWhatsNewRepository(this._db);

  final AppDatabase _db;

  @override
  Future<int?> lastBuild() async {
    final row =
        await (_db.select(_db.settings)
              ..where((s) => s.key.equals(LocalSettings.whatsNewBuild)))
            .getSingleOrNull();
    return int.tryParse(row?.value ?? '');
  }

  @override
  Future<void> record(int build) => _db
      .into(_db.settings)
      .insertOnConflictUpdate(
        SettingsCompanion.insert(
          key: LocalSettings.whatsNewBuild,
          value: '$build',
        ),
      );
}

/// The last handled build. In memory and already at the running build by
/// default (tests, a start-up without a database never show the sheet);
/// bootstrap overrides it with [SettingsWhatsNewRepository].
final whatsNewRepositoryProvider = Provider<WhatsNewRepository>(
  (ref) => InMemoryWhatsNewRepository(last: appBuild),
);

/// The running build; tests override it.
final appBuildProvider = Provider<int>((ref) => appBuild);

/// Reads the bundled notes of a build; null when it has none.
typedef WhatsNewLoader = Future<WhatsNewNotes?> Function(int build);

/// Reads `assets/whats_new/<build>.json` from [bundle]; null when the asset
/// is missing or malformed.
Future<WhatsNewNotes?> loadBundledWhatsNew(
  AssetBundle bundle,
  int build,
) async {
  try {
    return WhatsNewNotes.parse(
      await bundle.loadString('assets/whats_new/$build.json'),
    );
  } on FlutterError {
    return null;
  }
}

final whatsNewNotesLoaderProvider = Provider<WhatsNewLoader>(
  (ref) =>
      (build) => loadBundledWhatsNew(rootBundle, build),
);
