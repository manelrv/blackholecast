import 'package:blackholecast/domain/chapter.dart';
import 'package:blackholecast/domain/episode_player.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final chapters = [
    const Chapter(start: Duration.zero, title: 'Intro'),
    const Chapter(start: Duration(minutes: 1), title: 'Main'),
  ];

  test('a state has no chapters by default', () {
    expect(PlaybackState.idle.chapters, isEmpty);
    expect(PlaybackState.idle.chapter, isNull);
  });

  test('the current chapter follows the position', () {
    final state = PlaybackState(chapters: chapters);
    expect(state.chapter?.title, 'Intro');
    expect(
      state.copyWith(position: const Duration(minutes: 2)).chapter?.title,
      'Main',
    );
  });

  test('copyWith keeps the chapters and can replace them', () {
    final state = PlaybackState(chapters: chapters);
    expect(state.copyWith(playing: true).chapters, chapters);
    expect(state.copyWith(chapters: const []).chapters, isEmpty);
  });
}
