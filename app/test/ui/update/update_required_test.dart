import 'package:blackholecast/l10n/generated/app_localizations.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:blackholecast/state/providers.dart';
import 'package:blackholecast/state/update_required.dart';
import 'package:blackholecast/ui/update/update_required_screen.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_episode_player.dart';
import '../../support/fake_external_link_opener.dart';
import '../../support/pump_app.dart';

void main() {
  // title, body, button: the maintainer's texts (L26 of launch-fixes).
  const copy = <String, (String, String, String)>{
    'en': (
      'Update required',
      'This version of BlackholeCast no longer works with our server. Update the app to keep listening and syncing.',
      'Update',
    ),
    'es': (
      'Actualización necesaria',
      'Esta versión de BlackholeCast ya no funciona con nuestro servidor. Actualiza la app para seguir escuchando y sincronizando.',
      'Actualizar',
    ),
    'ca': (
      'Cal actualitzar',
      "Aquesta versió de BlackholeCast ja no funciona amb el nostre servidor. Actualitza l'app per continuar escoltant i sincronitzant.",
      'Actualitza',
    ),
  };

  late ProviderContainer container;
  late FakeExternalLinkOpener opener;

  Future<void> pump(
    WidgetTester tester, {
    String locale = 'en',
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    opener = FakeExternalLinkOpener();
    container = ProviderContainer(
      overrides: [
        externalLinkOpenerProvider.overrideWithValue(opener),
        episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
        appPlatformProvider.overrideWithValue(platform),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: Locale(locale),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const UpdateRequiredGate(child: Scaffold(body: Text('app'))),
        ),
      ),
    );
  }

  testWidgets('not blocked: the app shows and the screen does not', (
    tester,
  ) async {
    await pump(tester);
    expect(find.text('app'), findsOneWidget);
    expect(find.byType(UpdateRequiredScreen), findsNothing);
  });

  for (final lang in copy.keys) {
    testWidgets('blocked in $lang: the three texts, the app gone', (
      tester,
    ) async {
      final (title, body, button) = copy[lang]!;
      await pump(tester, locale: lang);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      expect(find.text(title), findsOneWidget);
      expect(find.text(body), findsOneWidget);
      expect(find.text(button), findsOneWidget);
      expect(find.text('app'), findsNothing);
    });
  }

  testWidgets('the screen reads as a heading and survives large text', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final handle = tester.ensureSemantics();
    await pump(tester);
    container.read(updateRequiredProvider.notifier).require();
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(
      tester.getSemantics(find.text('Update required')),
      matchesSemantics(label: 'Update required', isHeader: true),
    );
    handle.dispose();
  });

  group('focus while blocked', () {
    Future<(TextEditingController, FocusNode)> pumpField(
      WidgetTester tester,
    ) async {
      final controller = TextEditingController();
      final node = FocusNode();
      addTearDown(controller.dispose);
      addTearDown(node.dispose);
      opener = FakeExternalLinkOpener();
      container = ProviderContainer(
        overrides: [
          episodePlayerProvider.overrideWithValue(FakeEpisodePlayer()),
          externalLinkOpenerProvider.overrideWithValue(opener),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: UpdateRequiredGate(
              child: Scaffold(
                body: TextField(controller: controller, focusNode: node),
              ),
            ),
          ),
        ),
      );
      node.requestFocus();
      await tester.pump();
      tester.testTextInput.enterText('ab');
      await tester.pump();
      expect(node.hasFocus, isTrue);
      return (controller, node);
    }

    testWidgets('a focused text field loses focus and cannot be typed in', (
      tester,
    ) async {
      final (controller, node) = await pumpField(tester);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      expect(node.hasFocus, isFalse);
      expect(tester.testTextInput.hasAnyClients, isFalse);
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isFalse);
      expect(controller.text, 'ab');
    });

    testWidgets('the button of the screen is reachable by keyboard', (
      tester,
    ) async {
      await pumpField(tester);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        Focus.of(tester.element(find.text('Update'))).hasPrimaryFocus,
        isTrue,
      );
    });

    testWidgets('the field takes focus again once unblocked', (tester) async {
      final (_, node) = await pumpField(tester);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      container.read(updateRequiredProvider.notifier).clear();
      await tester.pump();
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isTrue);
    });
  });

  group('the car path', () {
    final api = Uri.parse('https://api.example.com');

    test('a 426 on a client built outside the scope blocks the app and a 2xx lifts it', () async {
      // As in bootstrapAudio: the flag is made first, shared by override.
      final flag = ValueNotifier<bool>(false);
      var status = 426;
      final car = apiClientOver(
        MockClient(
          (_) async => http.Response(
            status == 426 ? '{"error":{"code":"upgrade_required"}}' : '{}',
            status,
          ),
        ),
        apiBase: api,
        platform: TargetPlatform.android,
        updateRequired: flag,
      );
      final c = ProviderContainer(
        overrides: [updateRequiredFlagProvider.overrideWithValue(flag)],
      );
      addTearDown(c.dispose);
      expect(c.read(updateRequiredProvider), isFalse);
      await car.get(api.replace(path: '/v1/radio/stations'));
      expect(c.read(updateRequiredProvider), isTrue);
      status = 200;
      await car.get(api.replace(path: '/v1/radio/stations'));
      expect(c.read(updateRequiredProvider), isFalse);
    });

    testWidgets('it pauses playback like any other 426', (tester) async {
      final flag = ValueNotifier<bool>(false);
      final player = FakeEpisodePlayer();
      final podcast = podcastOf('Alpha', episodes: [episodeOf('one')]);
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: podcast.episodes.first,
          playing: true,
        ),
      );
      container = ProviderContainer(
        overrides: [
          updateRequiredFlagProvider.overrideWithValue(flag),
          episodePlayerProvider.overrideWithValue(player),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const UpdateRequiredGate(child: Scaffold(body: Text('app'))),
          ),
        ),
      );
      flag.value = true;
      await tester.pump();
      expect(find.byType(UpdateRequiredScreen), findsOneWidget);
      expect(player.pauseCalls, 1);
    });
  });

  group('playback while blocked', () {
    Future<FakeEpisodePlayer> pumpPlaying(
      WidgetTester tester, {
      bool playing = true,
    }) async {
      final player = FakeEpisodePlayer();
      final podcast = podcastOf('Alpha', episodes: [episodeOf('one')]);
      player.emit(
        PlaybackState(
          podcast: podcast,
          episode: podcast.episodes.first,
          playing: playing,
        ),
      );
      opener = FakeExternalLinkOpener();
      container = ProviderContainer(
        overrides: [
          episodePlayerProvider.overrideWithValue(player),
          externalLinkOpenerProvider.overrideWithValue(opener),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const UpdateRequiredGate(child: Scaffold(body: Text('app'))),
          ),
        ),
      );
      return player;
    }

    testWidgets('a playing episode is paused when the block starts', (
      tester,
    ) async {
      final player = await pumpPlaying(tester);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      expect(player.pauseCalls, 1);
      expect(player.state.playing, isFalse);
    });

    testWidgets('nothing is paused when nothing plays', (tester) async {
      final player = await pumpPlaying(tester, playing: false);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      expect(player.pauseCalls, 0);
    });

    PlaybackState playingState(FakeEpisodePlayer player) =>
        player.state.copyWith(playing: true);

    testWidgets('a play from outside while blocked is paused again', (
      tester,
    ) async {
      // The lock screen, a launcher shortcut, a key or the car start the
      // player without the screen.
      final player = await pumpPlaying(tester, playing: false);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      expect(player.pauseCalls, 0);
      player.emit(playingState(player));
      await tester.pump();
      expect(player.pauseCalls, 1);
      expect(player.state.playing, isFalse);
      player.emit(playingState(player));
      await tester.pump();
      expect(player.pauseCalls, 2);
      expect(player.state.playing, isFalse);
    });

    testWidgets('once unblocked, play works and is not paused', (tester) async {
      final player = await pumpPlaying(tester, playing: false);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      container.read(updateRequiredProvider.notifier).clear();
      await tester.pump();
      player.emit(playingState(player));
      await tester.pump();
      expect(player.pauseCalls, 0);
      expect(player.state.playing, isTrue);
    });

    testWidgets('lifting the block does not resume playback', (tester) async {
      final player = await pumpPlaying(tester);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      container.read(updateRequiredProvider.notifier).clear();
      await tester.pump();
      expect(player.resumeCalls, 0);
      expect(player.state.playing, isFalse);
    });
  });

  testWidgets('a served answer lifts the block and the app is back', (
    tester,
  ) async {
    await pump(tester);
    container.read(updateRequiredProvider.notifier).require();
    await tester.pump();
    container.read(updateRequiredProvider.notifier).clear();
    await tester.pump();
    expect(find.text('app'), findsOneWidget);
    expect(find.byType(UpdateRequiredScreen), findsNothing);
  });

  group('the button', () {
    const expected = <TargetPlatform, String>{
      TargetPlatform.android:
          'https://play.google.com/store/apps/details?id=com.blackholecast.app',
      TargetPlatform.iOS: 'https://apps.apple.com/app/id6842897629',
      TargetPlatform.macOS: 'https://apps.apple.com/app/id6842897629',
      TargetPlatform.windows: 'https://blackholecast.com/',
      TargetPlatform.linux: 'https://blackholecast.com/',
    };
    for (final platform in expected.keys) {
      testWidgets('opens ${expected[platform]} on ${platform.name}', (
        tester,
      ) async {
        await pump(tester, platform: platform);
        container.read(updateRequiredProvider.notifier).require();
        await tester.pump();
        await tester.tap(find.text('Update'));
        await tester.pump();
        expect(opener.opened, [expected[platform]]);
      });
    }

    testWidgets('Windows and Linux use the landing page in the UI language', (
      tester,
    ) async {
      await pump(tester, locale: 'es', platform: TargetPlatform.windows);
      container.read(updateRequiredProvider.notifier).require();
      await tester.pump();
      await tester.tap(find.text('Actualizar'));
      await tester.pump();
      expect(opener.opened, ['https://blackholecast.com/es/']);
    });
  });

  group('apiHttpClientProvider', () {
    final api = Uri.parse('https://api.example.com');
    late http.Request seen;
    late int status;
    late String body;

    ProviderContainer make() {
      final c = ProviderContainer(
        overrides: [
          apiBaseUrlProvider.overrideWithValue(api),
          appPlatformProvider.overrideWithValue(TargetPlatform.android),
          httpClientProvider.overrideWithValue(
            MockClient((r) async {
              seen = r;
              return http.Response(body, status);
            }),
          ),
        ],
      );
      addTearDown(c.dispose);
      return c;
    }

    Future<void> call(ProviderContainer c) =>
        c.read(apiHttpClientProvider).get(api.replace(path: '/v1/radio'));

    test(
      '426 upgrade_required blocks, a served answer lifts, headers sent',
      () async {
        final c = make();
        status = 426;
        body = '{"error":{"code":"upgrade_required","message":"x"}}';
        await call(c);
        expect(c.read(updateRequiredProvider), isTrue);
        expect(seen.headers['X-App-Platform'], 'android');
        expect(seen.headers['X-App-Build'], matches(RegExp(r'^\d+$')));
        status = 200;
        body = '{}';
        await call(c);
        expect(c.read(updateRequiredProvider), isFalse);
      },
    );

    test('other 426 codes, 500 and a failure never block', () async {
      final c = make();
      status = 426;
      body = '{"error":{"code":"nope"}}';
      await call(c);
      status = 500;
      await call(c);
      expect(c.read(updateRequiredProvider), isFalse);
      final failing = ProviderContainer(
        overrides: [
          apiBaseUrlProvider.overrideWithValue(api),
          httpClientProvider.overrideWithValue(
            MockClient((_) async => throw http.ClientException('offline')),
          ),
        ],
      );
      addTearDown(failing.dispose);
      await expectLater(call(failing), throwsA(isA<http.ClientException>()));
      expect(failing.read(updateRequiredProvider), isFalse);
    });

    test('a restart starts unblocked', () {
      expect(make().read(updateRequiredProvider), isFalse);
    });
  });
}
