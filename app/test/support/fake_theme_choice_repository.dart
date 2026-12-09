import 'dart:async';

import 'package:blackholecast/domain/appearance_mode.dart';

/// In-memory [ThemeChoiceRepository].
class FakeThemeChoiceRepository implements ThemeChoiceRepository {
  FakeThemeChoiceRepository([this.id = defaultThemeId]);

  String id;
  final _changes = StreamController<String>.broadcast();

  @override
  Stream<String> watch() async* {
    yield id;
    yield* _changes.stream;
  }

  @override
  Future<void> set(String id) async {
    this.id = id;
    _changes.add(id);
  }
}
