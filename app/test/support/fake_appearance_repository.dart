import 'dart:async';

import 'package:blackholecast/domain/appearance_mode.dart';

/// In-memory [AppearanceRepository].
class FakeAppearanceRepository implements AppearanceRepository {
  FakeAppearanceRepository([this._mode = AppearanceMode.system]);

  AppearanceMode _mode;
  final _changes = StreamController<AppearanceMode>.broadcast();

  AppearanceMode get mode => _mode;

  @override
  Stream<AppearanceMode> watch() async* {
    yield _mode;
    yield* _changes.stream;
  }

  @override
  Future<void> set(AppearanceMode mode) async {
    _mode = mode;
    _changes.add(mode);
  }
}
