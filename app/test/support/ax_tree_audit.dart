import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// A node the engine's AX bridge could not place in its tree.
class AxProblem {
  const AxProblem(this.kind, this.node, this.detail);

  final String kind;
  final SemanticsNode node;
  final String detail;

  @override
  String toString() => '$kind: node ${node.id} $detail';
}

/// Applies the rule of the engine's `ui::AXTree` to the semantics tree the
/// framework would send as one full update, in traversal order (the order the
/// bridge builds the AX tree from: `childrenInTraversalOrder`, with
/// OverlayPortal grafting): every attached node must be reachable from the
/// root through those children lists, and listed by one parent only.
///
/// An unreachable node makes `AXTree::Unserialize` fail with `N will not be in
/// the tree and is not the new root` (Flutter 3.50.0 picks the first node it
/// cannot attach as the root), after which every later update is rejected
/// (flutter/flutter#193588).
List<AxProblem> auditAxTree(TestWidgetsFlutterBinding binding) {
  final problems = <AxProblem>[];
  for (final view in binding.renderViews) {
    final root = view.owner?.semanticsOwner?.rootSemanticsNode;
    if (root == null) continue;
    final reachable = <SemanticsNode>{};
    final listedBy = <SemanticsNode, SemanticsNode>{};
    void walk(SemanticsNode node) {
      if (!reachable.add(node)) return;
      for (final child in node.debugListChildrenInOrder(
        DebugSemanticsDumpOrder.traversalOrder,
      )) {
        final other = listedBy[child];
        if (other != null && other != node) {
          problems.add(
            AxProblem(
              'listed twice',
              child,
              'under ${other.id} and ${node.id}',
            ),
          );
        }
        listedBy[child] = node;
        walk(child);
      }
    }

    walk(root);
    final seen = <SemanticsNode>{};
    void scan(RenderObject object) {
      final node = object.debugSemantics;
      if (node != null &&
          node.attached &&
          seen.add(node) &&
          !reachable.contains(node)) {
        problems.add(
          AxProblem(
            'unreachable from the root',
            node,
            '${node.getSemanticsData().label.isEmpty ? '' : '"${node.getSemanticsData().label}" '}'
                'rect ${node.rect} tooltip "${node.getSemanticsData().tooltip}" '
                'traversalParent ${node.getSemanticsData().traversalParentIdentifier} '
                'traversalChild ${node.getSemanticsData().traversalChildIdentifier} '
                'paintParent ${node.parent?.id} from ${object.runtimeType} '
                '${object.debugCreator}',
          ),
        );
      }
      object.visitChildren(scan);
    }

    scan(view);
  }
  return problems;
}

/// Runs [auditAxTree] after every frame and keeps what it found: the whole
/// flow of a test is held to the AX tree rule, not only its end.
///
/// Semantics must be on: [start] calls `tester.ensureSemantics()` and releases
/// it at teardown (or at [expectValid]).
class AxTreeWatcher {
  AxTreeWatcher._(this._binding);

  final TestWidgetsFlutterBinding _binding;
  late final SemanticsHandle _handle;
  var _active = true;
  var _frame = 0;
  final _seen = <String>{};

  /// What was found, once each, with the frame that first showed it.
  final problems = <String>[];

  static AxTreeWatcher start(WidgetTester tester) {
    final watcher = AxTreeWatcher._(tester.binding);
    watcher._handle = tester.ensureSemantics();
    addTearDown(watcher.stop);
    tester.binding.addPersistentFrameCallback(watcher._onFrame);
    return watcher;
  }

  void stop() {
    if (!_active) return;
    _active = false;
    _handle.dispose();
  }

  void _onFrame(Duration _) {
    if (!_active) return;
    _frame++;
    for (final problem in auditAxTree(_binding)) {
      final text = problem.toString();
      if (_seen.add(text)) problems.add('frame $_frame: $text');
    }
  }

  /// Stops watching and fails, naming each problem, when there was one.
  void expectValid() {
    stop();
    expect(
      problems,
      isEmpty,
      reason:
          'the AX bridge would reject a semantics update (or every later '
          'one):\n${problems.join('\n')}',
    );
  }
}
