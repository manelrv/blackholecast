import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/episode_player.dart';
import '../l10n/generated/app_localizations.dart';
import '../state/providers.dart';

/// Tells the listener that the player jumped over a sponsor chapter (D23,
/// S2): a SnackBar "Sponsor skipped" with "Undo", which seeks back to the
/// start of the chapter (the player does not skip it again in this load).
/// A jump that ended the episode ([SponsorSkip.undoable] false) shows the
/// SnackBar without Undo. Each jump ([PlaybackState.sponsorSkip] serial) is
/// shown once; Undo does nothing once another episode is loaded.
///
/// Wraps the app's content, under the [MaterialApp]'s messenger.
class SponsorSkipNotice extends ConsumerStatefulWidget {
  const SponsorSkipNotice({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<SponsorSkipNotice> createState() => _SponsorSkipNoticeState();
}

class _SponsorSkipNoticeState extends ConsumerState<SponsorSkipNotice> {
  /// The latest jump already shown.
  var _shown = 0;

  void _onState(AsyncValue<PlaybackState>? _, AsyncValue<PlaybackState> next) {
    final state = next.value;
    final skip = state?.sponsorSkip;
    if (state == null || skip == null || skip.serial <= _shown) return;
    _shown = skip.serial;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    final l10n = AppLocalizations.of(context);
    final loadId = state.loadId;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.playerSponsorSkipped),
          // With an action a SnackBar would stay until dismissed.
          persist: false,
          duration: const Duration(seconds: 6),
          action: skip.undoable
              ? SnackBarAction(
                  label: l10n.playerSponsorUndo,
                  onPressed: () => unawaited(_undo(skip, loadId)),
                )
              : null,
        ),
      );
  }

  Future<void> _undo(SponsorSkip skip, int loadId) async {
    final player = ref.read(episodePlayerProvider);
    final now = player.state;
    if (now.episode == null || now.loadId != loadId) return;
    await player.seek(skip.start);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(playbackStateProvider, _onState);
    return widget.child;
  }
}
