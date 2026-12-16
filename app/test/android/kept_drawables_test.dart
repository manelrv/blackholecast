import 'dart:io';

import 'package:blackholecast/data/player/episode_audio_handler.dart';
import 'package:blackholecast/domain/playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';

/// Drawables audio_service draws for its standard controls, looked up by name
/// (`MediaControl.play`, `.pause`, `.rewind`, `.fastForward`, `.stop`,
/// `.skipToNext`, `.skipToPrevious`). From Android 13 rewind and fast-forward
/// become custom actions, which need their icon to exist.
const _pluginControlIcons = {
  'audio_service_play_arrow',
  'audio_service_pause',
  'audio_service_fast_rewind',
  'audio_service_fast_forward',
  'audio_service_stop',
  'audio_service_skip_next',
  'audio_service_skip_previous',
};

/// Release builds shrink resources, and Android finds these drawables by name
/// at run time, so R8 sees no reference and drops them unless `keep.xml` keeps
/// them. A missing notification icon makes every playback state update fail
/// natively (no notification, no foreground service, playback killed).
void main() {
  test('every drawable looked up by name is kept in release builds', () {
    final keep = File('android/app/src/main/res/raw/keep.xml')
        .readAsStringSync();
    final patterns = [
      for (final m in RegExp(r'@drawable/([\w*]+)').allMatches(keep))
        RegExp('^${m.group(1)!.replaceAll('*', r'\w*')}\$'),
    ];
    final referenced = <String>{
      ..._pluginControlIcons,
      // Built from the speed, so not a literal in the source.
      for (final speed in [...speedPresets, 1.3])
        speedMediaControl(speed).androidIcon.replaceFirst('drawable/', ''),
    };
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      for (final m in RegExp(
        r'''['"]drawable/(\w+)['"]''',
      ).allMatches(file.readAsStringSync())) {
        referenced.add(m.group(1)!);
      }
    }
    expect(referenced, contains('ic_bookmark_notification'));
    final missing = [
      for (final name in referenced.toList()..sort())
        if (!patterns.any((p) => p.hasMatch(name))) name,
    ];
    expect(missing, isEmpty, reason: 'looked up by name but not in keep.xml');
  });
}
