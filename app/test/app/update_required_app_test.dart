import 'package:blackholecast/state/update_required.dart';
import 'package:blackholecast/ui/shell/app_shell.dart';
import 'package:blackholecast/ui/update/update_required_screen.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_podcast_repository.dart';
import '../support/pump_app.dart';

class _Blocked extends UpdateRequiredNotifier {
  @override
  bool build() => true;
}

void main() {
  testWidgets('the whole app is replaced by the update screen when blocked', (
    tester,
  ) async {
    await pumpApp(
      tester,
      FakePodcastRepository(),
      selectTab: false,
      overrides: [updateRequiredProvider.overrideWith(_Blocked.new)],
    );
    expect(find.byType(UpdateRequiredScreen), findsOneWidget);
    expect(find.text('Update required'), findsOneWidget);
    expect(find.byType(AppShell), findsNothing);
  });

  testWidgets('not blocked: the app shell shows, no update screen', (
    tester,
  ) async {
    await pumpApp(tester, FakePodcastRepository());
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.byType(UpdateRequiredScreen), findsNothing);
  });
}
