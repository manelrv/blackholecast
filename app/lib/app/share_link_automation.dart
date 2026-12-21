import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/share_link.dart';
import '../state/share_links.dart';
import '../ui/share/open_share_link.dart';

/// Opens every share link the app is opened with from outside (a tap on
/// `https://share.blackholecast.com/<code>` or `blackholecast://share/<code>`,
/// S8 of `odd/tasks/share-links.md`): the ones that arrived before the app was
/// ready (a cold start, queued by the native side until Dart asks) and the
/// ones that arrive while it runs. Sits under the navigator (around the home
/// screen), and acts after a frame so the screen exists whenever the link
/// arrives.
class ShareLinkAutomation extends ConsumerStatefulWidget {
  const ShareLinkAutomation({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<ShareLinkAutomation> createState() =>
      _ShareLinkAutomationState();
}

class _ShareLinkAutomationState extends ConsumerState<ShareLinkAutomation> {
  @override
  void initState() {
    super.initState();
    ref.read(incomingShareSourceProvider).listen(_onLink);
  }

  void _onLink(ShareLink link) {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      openShareLink(context, ref, link);
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
