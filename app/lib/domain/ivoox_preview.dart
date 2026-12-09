import 'podcast.dart';

/// Preview-only iVoox episodes (inbox I2, `odd/tasks/ivoox-preview-notice.md`).
///
/// iVoox serves other apps only a preview of about 10 minutes of its
/// Originals and fan-exclusive episodes, while the feed declares the full
/// length and size. Measured 2026-12-09: an Original declared 169,346,370
/// bytes and served 10,455,069; an ordinary episode served exactly what it
/// declared. We never bypass the preview: we only say what it is.

/// True when [url] is served by iVoox (`ivoox.com` or a subdomain).
bool isIvooxAudio(Uri url) {
  final host = url.host.toLowerCase();
  return host == 'ivoox.com' || host.endsWith('.ivoox.com');
}

/// The length of the preview when the file iVoox serves for [episode]
/// ([servedBytes]) is under half of the size its feed declares; null for a
/// whole episode, an episode outside iVoox, or when the feed declares no size
/// or no duration. The length scales the declared duration by the share of
/// bytes served.
Duration? ivooxPreviewLength(Episode episode, {required int servedBytes}) {
  final declared = episode.enclosure.lengthBytes;
  final duration = episode.duration;
  if (!isIvooxAudio(episode.enclosure.url) ||
      declared == null ||
      declared <= 0 ||
      duration == null ||
      servedBytes * 2 >= declared) {
    return null;
  }
  return Duration(
    microseconds: duration.inMicroseconds * servedBytes ~/ declared,
  );
}

/// The whole minutes shown for a preview of [length], rounded, at least 1.
int previewMinutes(Duration length) {
  final minutes = (length.inSeconds / 60).round();
  return minutes < 1 ? 1 : minutes;
}
