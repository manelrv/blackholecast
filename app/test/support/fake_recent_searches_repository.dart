import 'dart:async';

import 'package:blackholecast/domain/recent_searches.dart';

/// In-memory [RecentSearchesRepository] with the real ordering rules.
class FakeRecentSearchesRepository implements RecentSearchesRepository {
  FakeRecentSearchesRepository([List<String> initial = const []])
    : _items = List.of(initial);

  List<String> _items;
  final _changes = StreamController<List<String>>.broadcast();

  List<String> get items => List.unmodifiable(_items);

  void _set(List<String> next) {
    _items = next;
    _changes.add(items);
  }

  @override
  Stream<List<String>> watch() {
    late final StreamController<List<String>> controller;
    StreamSubscription<List<String>>? sub;
    controller = StreamController<List<String>>(
      onListen: () {
        controller.add(items);
        sub = _changes.stream.listen(controller.add);
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> add(String query) async => _set(withRecentSearch(_items, query));

  @override
  Future<void> remove(String query) async =>
      _set(withoutRecentSearch(_items, query));

  @override
  Future<void> clear() async => _set(const []);
}
