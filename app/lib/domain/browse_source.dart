import 'browse_tree.dart';

/// Where the car's browse tree gets its data: everything but the loaded
/// episode, which the audio handler adds.
abstract interface class BrowseSource {
  /// The current library, queue, started episodes, states and evaluated smart
  /// lists.
  Future<BrowseData> load();

  /// Fires when something the tree shows may have changed. May fire often
  /// (every saved listening position); the consumer coalesces.
  Stream<void> get changes;
}
