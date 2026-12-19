import 'package:flutter/rendering.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

/// A semantics node that kept its id but changed parent between two frames.
class SemanticsReparent {
  const SemanticsReparent({
    required this.frame,
    required this.id,
    required this.node,
    required this.oldParent,
    required this.newParent,
  });

  /// The frame (counted from [SemanticsReparentRecorder.start]) whose update
  /// moved the node.
  final int frame;
  final int id;

  /// What the node is, as the update carried it.
  final String node;

  /// Parent before and after, as `id label (flags)`; `-` for no parent (the
  /// root, or a parent that left the tree).
  final String oldParent;
  final String newParent;

  @override
  String toString() =>
      'frame $frame: node $id [$node] moved from parent [$oldParent] to '
      'parent [$newParent]';
}

/// Records, after every frame, which parent each semantics node has, and
/// reports every node that was in the previous frame and sits under another
/// parent now.
///
/// Why: Flutter 3.50.0's desktop accessibility bridge (the engine, not ours)
/// crashes in `AccessibilityBridge::CreateRemoveReparentedNodesUpdate` when
/// one semantics update moves a node to a new parent while a screen reader or
/// other accessibility client is active (flutter/flutter#175041, #193588,
/// #196872, #195144, #198684; fixed on master by #195448, not in 3.50.0). We
/// cannot change the engine, so no UI flow may produce that update shape.
///
/// A node that leaves and comes back with a new id is not a reparent: only an
/// id seen before (in the previous frame, or earlier and since gone) under a
/// different parent is.
///
/// Semantics must be on: [start] calls `tester.ensureSemantics()` and releases
/// it at teardown.
class SemanticsReparentRecorder {
  SemanticsReparentRecorder._(this._tester);

  final WidgetTester _tester;
  late final SemanticsHandle _handle;
  var _active = true;
  var _frame = 0;
  Map<int, _Entry> _previous = const {};
  final _lastSeen = <int, _Entry>{};

  /// Every reparent seen so far, in order.
  final reparents = <SemanticsReparent>[];

  static SemanticsReparentRecorder start(WidgetTester tester) {
    final recorder = SemanticsReparentRecorder._(tester);
    recorder._handle = tester.ensureSemantics();
    addTearDown(recorder.stop);
    tester.binding.addPersistentFrameCallback(recorder._onFrame);
    return recorder;
  }

  /// Stops recording and releases the semantics handle.
  void stop() {
    if (!_active) return;
    _active = false;
    _handle.dispose();
  }

  /// Forgets what was seen so far: use after the setup, before the flow.
  void reset() {
    reparents.clear();
    _lastSeen.clear();
    _previous = _snapshot();
  }

  /// Stops recording (a test must dispose its semantics handle before it ends)
  /// and fails, naming every reparent, when there was one.
  void expectNone() {
    stop();
    expect(
      reparents,
      isEmpty,
      reason: 'semantics nodes changed parent:\n${reparents.join('\n')}',
    );
  }

  void _onFrame(Duration _) {
    if (!_active) return;
    _frame++;
    final now = _snapshot();
    for (final MapEntry(key: id, value: entry) in now.entries) {
      // A node that left the tree and comes back (the same SemanticsNode
      // attached again) is compared with where it was last seen.
      final before = _previous[id] ?? _lastSeen[id];
      if (before == null || before.parent == entry.parent) continue;
      reparents.add(
        SemanticsReparent(
          frame: _frame,
          id: id,
          node: entry.description,
          oldParent: _describe(before.parent, _previous, _lastSeen),
          newParent: _describe(entry.parent, now),
        ),
      );
    }
    _lastSeen.addAll(now);
    _previous = now;
  }

  String _describe(int? id, Map<int, _Entry> tree, [Map<int, _Entry>? other]) =>
      id == null ? '-' : '$id ${(tree[id] ?? other?[id])?.description ?? '?'}';

  Map<int, _Entry> _snapshot() {
    final out = <int, _Entry>{};
    for (final view in _tester.binding.renderViews) {
      final root = view.owner?.semanticsOwner?.rootSemanticsNode;
      if (root != null) _walk(root, null, out);
    }
    return out;
  }

  void _walk(SemanticsNode node, int? parent, Map<int, _Entry> out) {
    final data = node.getSemanticsData();
    final text = [
      if (data.label.isNotEmpty) '"${data.label}"',
      if (data.value.isNotEmpty) 'value "${data.value}"',
      if (data.tooltip.isNotEmpty) 'tooltip "${data.tooltip}"',
      data.flagsCollection.toString(),
      'rect ${node.rect}',
    ].join(' ');
    out[node.id] = _Entry(parent, text);
    node.visitChildren((child) {
      _walk(child, node.id, out);
      return true;
    });
  }
}

class _Entry {
  const _Entry(this.parent, this.description);

  final int? parent;
  final String description;
}
