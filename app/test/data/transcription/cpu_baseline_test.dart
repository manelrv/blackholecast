import 'dart:ffi' show Abi;

import 'package:flutter_test/flutter_test.dart';
import 'package:whisper_engine/src/backend.dart';
import 'package:whisper_engine/src/bindings.dart';
import 'package:whisper_engine/src/cpu_baseline.dart';

String _x86(List<String> flags) =>
    'processor\t: 0\nvendor_id\t: GenuineIntel\nflags\t\t: ${flags.join(' ')}\n\n';

String _arm(List<String> features) =>
    'processor\t: 0\nBogoMIPS\t: 50.00\nFeatures\t: ${features.join(' ')}\n'
    'CPU implementer\t: 0x41\n\n';

const _x86Baseline = ['sse4_2', 'avx', 'avx2', 'fma', 'f16c', 'bmi2'];
const _armBaseline = ['fp', 'asimd', 'fphp', 'asimdhp', 'asimddp'];

void main() {
  group('missingCpuBaseline x86_64', () {
    test('a CPU with the whole baseline is accepted', () {
      expect(missingCpuBaseline(_x86(_x86Baseline), Abi.linuxX64), isNull);
    });

    for (final flag in ['avx2', 'fma', 'f16c', 'bmi2']) {
      test('without $flag it names the flag', () {
        final flags = [..._x86Baseline]..remove(flag);
        final missing = missingCpuBaseline(_x86(flags), Abi.linuxX64);
        expect(missing, isNotNull);
        expect(missing, contains(flag));
      });
    }

    test('flags are whole words (avx2_foo is not avx2)', () {
      final flags = [..._x86Baseline]
        ..remove('avx2')
        ..add('avx2_foo');
      expect(missingCpuBaseline(_x86(flags), Abi.linuxX64), contains('avx2'));
    });

    test('every processor entry must have the baseline', () {
      final text = _x86(_x86Baseline) + _x86(['avx', 'fma', 'f16c', 'bmi2']);
      expect(missingCpuBaseline(text, Abi.linuxX64), contains('avx2'));
    });
  });

  group('missingCpuBaseline aarch64', () {
    test('a CPU with asimddp and fphp is accepted', () {
      expect(missingCpuBaseline(_arm(_armBaseline), Abi.linuxArm64), isNull);
    });

    for (final feature in ['asimddp', 'fphp']) {
      test('without $feature it names the feature', () {
        final features = [..._armBaseline]..remove(feature);
        final missing = missingCpuBaseline(_arm(features), Abi.linuxArm64);
        expect(missing, isNotNull);
        expect(missing, contains(feature));
      });
    }

    test('x86 flags lines are not read on arm64', () {
      expect(
        missingCpuBaseline(_x86(_x86Baseline), Abi.linuxArm64),
        isNull,
        reason: 'no Features line: unknown, never blocks',
      );
    });
  });

  group('missingCpuBaseline never blocks on unknown input', () {
    test('empty text', () {
      expect(missingCpuBaseline('', Abi.linuxX64), isNull);
      expect(missingCpuBaseline('', Abi.linuxArm64), isNull);
    });

    test('text without a flags line', () {
      expect(missingCpuBaseline('processor : 0\n', Abi.linuxX64), isNull);
    });

    test('another architecture', () {
      expect(missingCpuBaseline('flags : sse', Abi.linuxRiscv64), isNull);
    });
  });

  group('missingWindowsCpuBaseline', () {
    // The processor feature numbers of IsProcessorFeaturePresent.
    const pfAvx2 = 40;
    const pfArmDotProduct = 43;
    // A Windows 11 build that knows both flags.
    const win11 = 26100;

    test('x64 with AVX2 is accepted', () {
      expect(
        missingWindowsCpuBaseline((f) => f == pfAvx2, Abi.windowsX64, win11),
        isNull,
      );
    });

    test('x64 without AVX2 names it on a build that knows the flag', () {
      expect(
        missingWindowsCpuBaseline((_) => false, Abi.windowsX64, win11),
        contains('AVX2'),
      );
    });

    test('ARM64 with the dot product is accepted', () {
      expect(
        missingWindowsCpuBaseline(
          (f) => f == pfArmDotProduct,
          Abi.windowsArm64,
          win11,
        ),
        isNull,
      );
    });

    test('ARM64 without the dot product names it on a build that knows it', () {
      expect(
        missingWindowsCpuBaseline((_) => false, Abi.windowsArm64, win11),
        contains('dot product'),
      );
    });

    test('a build older than the flag never blocks (the flag reads false)', () {
      // Windows 10 22H2 (19045) knows no dot product flag; Windows 10 1703
      // (15063) knows no AVX2 flag. A capable CPU must not be refused.
      expect(
        missingWindowsCpuBaseline((_) => false, Abi.windowsArm64, 19045),
        isNull,
      );
      expect(
        missingWindowsCpuBaseline((_) => false, Abi.windowsX64, 15063),
        isNull,
      );
    });

    test('an unknown build number never blocks', () {
      expect(
        missingWindowsCpuBaseline((_) => false, Abi.windowsX64, 0),
        isNull,
      );
      expect(
        missingWindowsCpuBaseline((_) => false, Abi.windowsArm64, 0),
        isNull,
      );
    });

    test('each architecture asks only its own feature', () {
      expect(
        missingWindowsCpuBaseline(
          (f) => f == pfArmDotProduct,
          Abi.windowsX64,
          win11,
        ),
        contains('AVX2'),
      );
      expect(
        missingWindowsCpuBaseline((f) => f == pfAvx2, Abi.windowsArm64, win11),
        contains('dot product'),
      );
    });

    test('another architecture never blocks', () {
      expect(
        missingWindowsCpuBaseline((_) => false, Abi.linuxX64, win11),
        isNull,
      );
    });
  });

  group('Bindings.open', () {
    test('a library that cannot be loaded is WhisperErrorCode.unavailable', () {
      // No libwhisper_engine.so on a test host (Linux: dlopen fails; macOS:
      // the process has no bhc_api_version symbol): ArgumentError inside.
      expect(
        Bindings.open,
        throwsA(
          isA<WhisperException>().having(
            (e) => e.code,
            'code',
            WhisperErrorCode.unavailable,
          ),
        ),
      );
    });
  });
}
