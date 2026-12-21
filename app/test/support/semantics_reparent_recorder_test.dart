import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'semantics_reparent_recorder.dart';

/// A subtree that moves from one parent to another through a GlobalKey keeps
/// its semantics node: the recorder must say so, and say nothing for a plain
/// rebuild.
void main() {
  final key = GlobalKey();

  Widget app({required bool inFirst}) {
    final moved = Semantics(
      key: key,
      label: 'moved',
      container: true,
      child: const SizedBox(width: 20, height: 20),
    );
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Column(
        children: [
          Semantics(
            label: 'first',
            container: true,
            explicitChildNodes: true,
            child: SizedBox(height: 40, child: inFirst ? moved : null),
          ),
          Semantics(
            label: 'second',
            container: true,
            explicitChildNodes: true,
            child: SizedBox(height: 40, child: inFirst ? null : moved),
          ),
        ],
      ),
    );
  }

  testWidgets('reports a node that moves to another parent', (tester) async {
    final recorder = SemanticsReparentRecorder.start(tester);
    await tester.pumpWidget(app(inFirst: true));
    recorder.reset();
    await tester.pumpWidget(app(inFirst: false));
    recorder.stop();
    expect(recorder.reparents, hasLength(1));
    final r = recorder.reparents.single;
    expect(r.node, contains('"moved"'));
    expect(r.oldParent, contains('"first"'));
    expect(r.newParent, contains('"second"'));
  });

  testWidgets('says nothing when nodes stay under their parent', (
    tester,
  ) async {
    final recorder = SemanticsReparentRecorder.start(tester);
    await tester.pumpWidget(app(inFirst: true));
    recorder.reset();
    await tester.pumpWidget(app(inFirst: true));
    recorder.expectNone();
  });
}
