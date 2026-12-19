/// Files dragged onto the app's window (T6 of `odd/tasks/i42-local-audio.md`,
/// S2). Pure Dart.
library;

/// What the native window tells Dart about files being dragged over it.
///
/// `.opml` and data-export `.zip` files do not come here: the native side
/// reads them and hands them over like an opened file (`IncomingOpmlSource`),
/// as it always did. Everything else arrives as local paths, whatever its
/// extension: Dart decides what to do with it (My files accepts the formats of
/// `localFileExtensions` and refuses the rest naming the extension).
abstract interface class FileDropSource {
  /// [onHover] is called with true when files are dragged over the window and
  /// false when they leave or are dropped; [onDrop] with the paths of the
  /// files dropped (never empty).
  ///
  /// Drops that happened before this call (the app was still starting) are
  /// delivered by it, once each, all together to [onEarly]; without one they
  /// go to [onDrop] like the rest.
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<String> paths) onDrop,
    void Function(List<String> paths)? onEarly,
  });

  /// Tells the native side that [path] was handed over and is no longer
  /// needed (imported, refused or failed), so it can give back the access it
  /// holds to the file. Called once for each path delivered to [listen]'s
  /// `onDrop`.
  void release(String path);
}

/// No native side (tests, phones, Windows, Linux).
class NoFileDropSource implements FileDropSource {
  const NoFileDropSource();

  @override
  void listen({
    required void Function(bool over) onHover,
    required void Function(List<String> paths) onDrop,
    void Function(List<String> paths)? onEarly,
  }) {}

  @override
  void release(String path) {}
}
