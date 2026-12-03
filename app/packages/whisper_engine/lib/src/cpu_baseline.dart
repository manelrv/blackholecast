import 'dart:ffi' show Abi;

/// What the Linux build needs from the CPU (see linux/CMakeLists.txt): x86-64-v3
/// features on x86_64, `armv8.2-a+fp16+dotprod` on arm64.
const _x86Flags = ['avx2', 'fma', 'f16c', 'bmi2'];
const _armFeatures = ['asimddp', 'fphp'];

/// The text of the first CPU feature the build needs and [cpuinfo] (the
/// contents of /proc/cpuinfo) lacks, or null when the baseline is met.
///
/// Null as well when it cannot tell (another architecture, no `flags` or
/// `Features` line): the native check in `bhc_engine_load` decides then. Every
/// processor entry must have the baseline.
String? missingCpuBaseline(String cpuinfo, Abi abi) {
  final String key;
  final List<String> required;
  if (abi == Abi.linuxX64) {
    key = 'flags';
    required = _x86Flags;
  } else if (abi == Abi.linuxArm64) {
    key = 'Features';
    required = _armFeatures;
  } else {
    return null;
  }
  for (final line in cpuinfo.split('\n')) {
    final colon = line.indexOf(':');
    if (colon < 0 || line.substring(0, colon).trim() != key) continue;
    final have = line.substring(colon + 1).trim().split(RegExp(r'\s+')).toSet();
    for (final feature in required) {
      if (!have.contains(feature)) return feature;
    }
  }
  return null;
}
