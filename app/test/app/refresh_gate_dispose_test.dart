import 'package:blackholecast/app/refresh_on_resume.dart';
import 'package:blackholecast/domain/podcast.dart';
import 'package:blackholecast/domain/podcast_repository.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _SilentRepository implements PodcastRepository {
  int active = 0;
  @override
  Stream<List<Podcast>> watchSubscriptions() => Stream.multi((s) {
    active++;
    s.onCancel = () => active--;
  });

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('disposing start cancels every pending subscription observer', (
    tester,
  ) async {
    final repo = _SilentRepository();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [podcastRepositoryProvider.overrideWithValue(repo)],
        child: const Directionality(
          textDirection: TextDirection.ltr,
          child: RefreshOnResume(child: SizedBox()),
        ),
      ),
    );
    await tester.pump();
    expect(repo.active, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(repo.active, 0);
  });
}
