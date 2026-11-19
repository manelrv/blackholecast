/// The kind of connection the device currently uses (waiting-for-Wi-Fi
/// feedback on downloads).
///
/// Pure Dart: the real implementation over `connectivity_plus` is in
/// `data/network/`.
library;

enum NetworkType {
  /// Wi-Fi (or ethernet): unmetered, so Wi-Fi-only downloads may run.
  wifi,

  /// A cellular connection.
  mobile,

  /// No connection at all.
  none,

  /// Anything else (VPN only, Bluetooth, satellite, unknown): nothing is
  /// claimed about it.
  other,
}

/// The current connection type, as a stream.
///
/// It is a hint, not a guarantee: a connection can be up without reaching the
/// internet (captive portals), and a metered Wi-Fi is still reported as
/// [NetworkType.wifi].
abstract interface class NetworkStatus {
  /// Emits the current type on listen, then every change (distinct values).
  Stream<NetworkType> watch();
}
