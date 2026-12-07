import Foundation
import Testing

// The widget's timeline rules (WidgetData.swift is compiled into this test
// target as well as into the widget extension).
struct WidgetTimelineTests {
  private func stored(position: TimeInterval, duration: TimeInterval) -> PlayerSnapshot {
    var s = PlayerSnapshot.sample
    s.publishedAt = Date(timeIntervalSince1970: 1_800_000_000)
    s.playing = true
    s.position = position
    s.duration = duration
    return s
  }

  @Test func episodeEndDoesNotMoveTimerAnchor() {
    let stored = stored(position: 55, duration: 60)
    let entries = PlayerSnapshot.entries(for: stored, now: stored.publishedAt)
    #expect(entries[1].snapshot.position == 60)
    #expect(entries[1].snapshot.playbackRange == stored.playbackRange)
    // Every entry of one publication ends its timer at the same date.
    for entry in entries where entry.snapshot.playing {
      #expect(entry.snapshot.playbackRange == stored.playbackRange)
    }
  }

  @Test func playingEntriesMoveOnWhilePausedStaysStill() {
    let playing = stored(position: 100, duration: 3000)
    let entries = PlayerSnapshot.entries(for: playing, now: playing.publishedAt)
    #expect(entries[0].snapshot.position == 100)
    #expect(entries[1].snapshot.position == 115)
    #expect(entries.last?.snapshot.playing == false)
    var paused = playing
    paused.playing = false
    #expect(PlayerSnapshot.entries(for: paused, now: playing.publishedAt).count == 1)
  }
}
