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

/// The text of the feature the Windows build needs and [isPresent] (Win32
/// `IsProcessorFeaturePresent`) lacks, or null when the baseline is met (see
/// windows/CMakeLists.txt).
///
/// Windows has a flag for AVX2 (`PF_AVX2_INSTRUCTIONS_AVAILABLE`, 40) and for
/// the ARMv8.2 dot product (`PF_ARM_V82_DP_INSTRUCTIONS_AVAILABLE`, 43), but
/// none for FMA, F16C, BMI2 or fp16. Every x64 CPU with AVX2 has the first
/// three and every ARM core with the dot product has fp16; the native check in
/// `bhc_engine_load` reads CPUID and answers `cpuUnsupported` for an unusual
/// virtual CPU that hides them. Null as well for another architecture.
String? missingWindowsCpuBaseline(
  bool Function(int feature) isPresent,
  Abi abi,
) {
  if (abi == Abi.windowsX64) {
    return isPresent(_pfAvx2) ? null : 'AVX2';
  }
  if (abi == Abi.windowsArm64) {
    return isPresent(_pfArmV82DotProduct) ? null : 'the ARMv8.2 dot product';
  }
  return null;
}

const _pfAvx2 = 40;
const _pfArmV82DotProduct = 43;
