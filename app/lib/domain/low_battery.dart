/// Low battery (D50): the condition under which the automatic transcription
/// queue does not start new jobs. Only the Mac reads it; Linux and Windows
/// are never low.
library;

/// The level under which a battery that is not charging is low.
const lowBatteryPercent = 20;

/// Whether the battery is low: below [lowBatteryPercent] and not [charging],
/// or the system's power-saving mode is on ([lowPowerMode], Low Power Mode on
/// macOS). A null [percent] is a machine without a battery (a desktop Mac),
/// which only the power-saving mode can make low.
bool isLowBattery({
  required int? percent,
  required bool charging,
  bool lowPowerMode = false,
}) =>
    lowPowerMode ||
    (percent != null && percent < lowBatteryPercent && !charging);

/// Whether the battery is low, as a stream.
abstract interface class LowBatteryStatus {
  /// The value now, then every change (equal values are not repeated).
  Stream<bool> watch();
}

/// Where there is no reader (Linux, Windows): never low.
class NeverLowBattery implements LowBatteryStatus {
  const NeverLowBattery();

  @override
  Stream<bool> watch() => Stream.value(false);
}
