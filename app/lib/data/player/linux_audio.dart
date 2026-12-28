import 'package:audio_service_mpris/audio_service_mpris.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';

import '../../domain/playback_settings.dart';
import '../transcription/device_log.dart';

/// Makes `just_audio` play on libmpv (`just_audio_media_kit`): `just_audio`
/// itself has no Linux implementation. Call it on Linux only, before the first
/// `AudioPlayer` is created. Only Linux is enabled: every other platform keeps
/// its own `just_audio` implementation.
///
/// Returns false, after saying why in the device log, when libmpv cannot be
/// loaded (no `libmpv2` on the host): the app then starts without playback and
/// a play attempt fails through the player's usual error path. [initialize]
/// and [log] are for tests.
bool useLibmpvPlayback({
  void Function() initialize = _initializeLibmpv,
  void Function(String line) log = deviceLog,
}) {
  try {
    initialize();
    return true;
  } catch (e) {
    log(
      'Playback unavailable: libmpv could not be loaded (${e.runtimeType}). '
      'Install libmpv2 (libmpv.so.2) to play audio.',
    );
    return false;
  }
}

void _initializeLibmpv() {
  JustAudioMediaKit.ensureInitialized(
    linux: true,
    windows: false,
    android: false,
    iOS: false,
    macOS: false,
  );
  // The name `pavucontrol` and the sound settings show for the stream.
  JustAudioMediaKit.title = 'BlackholeCast';
}

/// The D-Bus name of the MPRIS player: `org.mpris.MediaPlayer2.<name>.instance<PID>`.
const mprisBusName = 'blackholecast';

/// The desktop entry of the app (the `.desktop` file without its extension),
/// which is the application id.
const mprisDesktopEntry = 'com.blackholecast.BlackholeCast';

/// Registers the MPRIS media session (`audio_service_mpris`): the desktop's
/// media controls, the media keys and `playerctl` drive the audio handler like
/// a headset does. Call it on Linux only, before `AudioService.init`.
void startMprisSession() {
  AudioServiceMpris.init(
    dBusName: mprisBusName,
    identity: 'BlackholeCast',
    desktopEntry: mprisDesktopEntry,
    canControl: true,
    canPlay: true,
    canPause: true,
    canGoNext: true,
    canGoPrevious: true,
    minimumRate: minSpeed,
    maximumRate: maxSpeed,
  );
}
