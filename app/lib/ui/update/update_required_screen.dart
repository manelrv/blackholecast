import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../domain/episode_player.dart' show PlaybackState;
import '../../l10n/generated/app_localizations.dart';
import '../../state/providers.dart'
    show episodePlayerProvider, externalLinkOpenerProvider;
import '../../state/update_required.dart';
import '../share/share_text.dart';
import '../theme/bhc_tokens.dart';
import '../widgets/readable_width.dart';

/// Where the update screen's button goes on [platform] (T9, D57): Google Play
/// on Android, the App Store page on iOS and macOS (one record, D56); Windows
/// and Linux get the landing page in the UI language until T19/T20 add a
/// download page.
String updateStoreUrl(TargetPlatform platform, AppLocalizations l10n) =>
    switch (platform) {
      TargetPlatform.android =>
        'https://play.google.com/store/apps/details?id=com.blackholecast.app',
      TargetPlatform.iOS ||
      TargetPlatform.macOS => 'https://apps.apple.com/app/id6842897629',
      _ => shareLandingUrl(l10n),
    };

/// Shows [child] (the whole app) until the server refuses this build, then
/// only the update screen ("Bloqueo total", D57). [child] stays mounted but
/// off screen, so the navigation state is back as it was when the block
/// lifts, and nothing of it can be seen, tapped or read by a screen reader.
///
/// While blocked, nothing plays, whatever starts it (the lock screen, a
/// launcher or keyboard shortcut, the car): playback is paused when the block
/// starts and again every time the player starts playing. Nothing is resumed
/// when the block lifts.
class UpdateRequiredGate extends ConsumerStatefulWidget {
  const UpdateRequiredGate({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<UpdateRequiredGate> createState() => _UpdateRequiredGateState();
}

class _UpdateRequiredGateState extends ConsumerState<UpdateRequiredGate> {
  StreamSubscription<PlaybackState>? _watching;

  @override
  void initState() {
    super.initState();
    if (ref.read(updateRequiredProvider)) _block();
  }

  void _block() {
    // The hidden app must not keep the keyboard (a Search field): focus goes
    // and the subtree below cannot take it while blocked.
    FocusManager.instance.primaryFocus?.unfocus();
    _pauseIfPlaying();
    _watching ??= ref.read(episodePlayerProvider).states.listen((state) {
      if (state.playing) _pauseIfPlaying();
    });
  }

  void _unblock() {
    unawaited(_watching?.cancel());
    _watching = null;
  }

  void _pauseIfPlaying() {
    final player = ref.read(episodePlayerProvider);
    if (player.state.playing) unawaited(player.pause());
  }

  @override
  void dispose() {
    _unblock();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(updateRequiredProvider, (was, blocked) {
      if (blocked) {
        _block();
      } else {
        _unblock();
      }
    });
    final blocked = ref.watch(updateRequiredProvider);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Offstage(
          offstage: blocked,
          child: ExcludeFocus(excluding: blocked, child: widget.child),
        ),
        if (blocked) const Positioned.fill(child: UpdateRequiredScreen()),
      ],
    );
  }
}

/// The full-screen "update required" state: the title, the reason and one
/// button to the store.
class UpdateRequiredScreen extends ConsumerWidget {
  const UpdateRequiredScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(BhcSpacing.xl),
            child: ReadableWidth(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Semantics(
                    container: true,
                    header: true,
                    child: Text(
                      l10n.updateRequiredTitle,
                      style: theme.textTheme.headlineSmall,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: BhcSpacing.md),
                  Text(
                    l10n.updateRequiredBody,
                    style: theme.textTheme.bodyLarge,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: BhcSpacing.xl),
                  FilledButton(
                    autofocus: true,
                    onPressed: () => unawaited(
                      ref
                          .read(externalLinkOpenerProvider)
                          .open(
                            updateStoreUrl(ref.read(appPlatformProvider), l10n),
                          ),
                    ),
                    child: Text(l10n.updateRequiredButton),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
