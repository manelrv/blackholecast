import 'dart:async';

import 'package:blackholecast/domain/smart_list.dart';

/// In-memory [SmartListRepository]: same trimming, normalizing and refusal
/// rules as the drift one, no stamps; [writes] records every change.
class FakeSmartListRepository implements SmartListRepository {
  FakeSmartListRepository([Iterable<SmartList> initial = const []]) {
    for (final l in initial) {
      _lists[l.id] = l;
    }
  }

  final _lists = <String, SmartList>{};
  final _changes = StreamController<void>.broadcast();

  /// Names of the calls that changed something, in order.
  final writes = <String>[];

  List<SmartList> get current {
    final all = _lists.values.toList()
      ..sort((a, b) {
        final c = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return c != 0 ? c : a.id.compareTo(b.id);
      });
    return List.unmodifiable(all);
  }

  SmartList _checked(SmartList list) {
    if (!list.isValid) throw InvalidSmartListException(list.issues);
    final stored = list.copyWith(
      name: list.name.trim(),
      definition: list.definition.normalized(),
    );
    if (!stored.isValid) throw InvalidSmartListException(stored.issues);
    return stored;
  }

  @override
  Stream<List<SmartList>> watchAll() {
    late final StreamController<List<SmartList>> controller;
    StreamSubscription<void>? sub;
    controller = StreamController<List<SmartList>>(
      onListen: () {
        controller.add(current);
        sub = _changes.stream.listen((_) => controller.add(current));
      },
      onCancel: () => sub?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<SmartList?> get(String id) async => _lists[id];

  @override
  Future<SmartList> create({
    required String name,
    required SmartListColour colour,
    required SmartListDefinition definition,
  }) async {
    final list = _checked(
      SmartList(
        id: newSmartListId(),
        name: name,
        colour: colour,
        definition: definition,
      ),
    );
    _lists[list.id] = list;
    writes.add('create');
    _changes.add(null);
    return list;
  }

  @override
  Future<void> update(SmartList list) async {
    final stored = _checked(list);
    final old = _lists[list.id];
    if (old == null || old == stored) return;
    _lists[list.id] = stored;
    writes.add('update');
    _changes.add(null);
  }

  @override
  Future<void> delete(String id) async {
    if (_lists.remove(id) == null) return;
    writes.add('delete');
    _changes.add(null);
  }
}
