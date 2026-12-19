import Cocoa
import FlutterMacOS
import Testing
@testable import BlackholeCast

struct RunnerTests {

  func testExample() {
    // If you add code to the Runner application, consider adding tests here.
    // See https://developer.apple.com/xcode/swift-testing/ for more information about using
    // Swift Testing.
  }

}

struct DropRoutingTests {
  @Test func archiveAndAudioRouting() throws {
    func file(_ name: String) -> URL {
      URL(fileURLWithPath: "/tmp/\(name)", isDirectory: false)
    }
    let opml = file("Feeds.OPML")
    let zip = file("Export.ZIP")
    let audio = file("01 – Audio #1.MP3")
    let text = file("Notes.txt")
    for archive in [opml, zip] {
      let single = try #require(OpmlOpenBridge.planDrop([archive]))
      #expect(single.archive == archive)
      #expect(single.others.isEmpty)
      let mixed = try #require(OpmlOpenBridge.planDrop([audio, archive, text]))
      #expect(mixed.archive == archive)
      #expect(mixed.others == [audio, text])
    }
    let others = try #require(OpmlOpenBridge.planDrop([audio, text]))
    #expect(others.archive == nil)
    #expect(others.others == [audio, text])
    #expect(OpmlOpenBridge.planDrop([]) == nil)
    #expect(OpmlOpenBridge.planDrop([audio, opml, zip]) == nil)
    let folder = URL(fileURLWithPath: "/tmp/Folder.mp3", isDirectory: true)
    #expect(OpmlOpenBridge.planDrop([audio, folder]) == nil)
    let web = try #require(URL(string: "https://example.com/audio.mp3"))
    #expect(OpmlOpenBridge.planDrop([web]) == nil)
  }
}

/// Counts the starts and stops of scoped access, to check each start has one
/// stop.
final class AccessCounter {
  var started: [String] = []
  var stopped: [String] = []
  var denied: Set<String> = []

  func ledger() -> ScopedAccessLedger {
    ScopedAccessLedger(
      start: { [self] url in
        started.append(url.path)
        return !denied.contains(url.lastPathComponent)
      },
      stop: { [self] url in stopped.append(url.path) })
  }

  /// Successful starts minus stops: grants that should still be held.
  var outstanding: Int { started.count - denied.count - stopped.count }
}

func url(_ name: String) -> URL { URL(fileURLWithPath: "/tmp/\(name)") }

struct ScopedAccessLedgerTests {
  @Test func everyStartHasExactlyOneStop() {
    let counter = AccessCounter()
    counter.denied = ["denied.mp3"]
    var ledger = counter.ledger()
    let first = ledger.acquire(url("one.mp3"))
    let second = ledger.acquire(url("one.mp3"))
    let denied = ledger.acquire(url("denied.mp3"))
    #expect(first != second && denied != first && denied != second)
    // The denied delivery has its slot but holds nothing.
    #expect(ledger.heldCount == 2)
    ledger.release(token: denied)
    #expect(counter.stopped.isEmpty)
    ledger.release(path: "/tmp/one.mp3")
    #expect(counter.stopped == ["/tmp/one.mp3"])
    // The token that is gone does nothing; the other one is still held.
    ledger.release(token: first)
    #expect(counter.stopped.count == 1)
    #expect(ledger.heldCount == 1)
    ledger.release(token: second)
    ledger.release(path: "/tmp/one.mp3")
    ledger.release(path: "/tmp/unknown.mp3")
    #expect(ledger.heldCount == 0)
    #expect(counter.stopped.count == 2)
  }
}

struct FileDropBridgeTests {
  /// A bridge whose hand-overs are recorded and answered by `answer`.
  func bridge(_ counter: AccessCounter, answer: @escaping (Int) -> Bool = { _ in true })
    -> (FileDropBridge, () -> [[String]])
  {
    let bridge = FileDropBridge(access: counter.ledger())
    var sent: [[String]] = []
    bridge.send = { paths, done in
      sent.append(paths)
      done(answer(sent.count))
    }
    return (bridge, { sent })
  }

  @Test func dropsThatWaitHoldNoGrantAndTerminateDropsThem() {
    let counter = AccessCounter()
    let (bridge, sent) = bridge(counter)
    bridge.drop(urls: [url("a.mp3"), url("b.mp3")])
    bridge.drop(urls: [url("c.mp3")])
    #expect(bridge.pendingDrops == 2)
    #expect(counter.started.isEmpty)
    #expect(bridge.heldGrants == 0)
    bridge.terminate()
    #expect(bridge.pendingDrops == 0)
    #expect(bridge.takePending().isEmpty)
    #expect(counter.started.isEmpty)
    #expect(sent().isEmpty)
  }

  @Test func takePendingGrantsOnlyWhatIsHandedOverAndTerminateReleasesAll() {
    let counter = AccessCounter()
    let (bridge, _) = bridge(counter)
    bridge.drop(urls: [url("a.mp3"), url("b.mp3")])
    bridge.drop(urls: [url("c.mp3")])
    #expect(bridge.takePending() == [["/tmp/a.mp3", "/tmp/b.mp3"], ["/tmp/c.mp3"]])
    #expect(bridge.heldGrants == 3)
    bridge.release(path: "/tmp/a.mp3")
    #expect(bridge.heldGrants == 2)
    bridge.terminate()
    #expect(bridge.heldGrants == 0)
    #expect(counter.started.count == 3)
    #expect(counter.stopped.count == 3)
    // Warm from now on: nothing waits.
    bridge.drop(urls: [url("d.mp3")])
    #expect(bridge.pendingDrops == 0)
  }

  @Test func aFailedHandOverReleasesOnlyItsOwnGrant() {
    let counter = AccessCounter()
    // The first delivery is taken, the second (same path) is not.
    let (bridge, sent) = bridge(counter, answer: { $0 == 1 })
    _ = bridge.takePending()
    bridge.drop(urls: [url("a.mp3")])
    #expect(bridge.heldGrants == 1)
    bridge.drop(urls: [url("a.mp3")])
    #expect(sent().count == 2)
    // The failed one gave its grant back; the earlier one is still in use.
    #expect(counter.started.count == 2)
    #expect(counter.stopped.count == 1)
    #expect(bridge.heldGrants == 1)
    // Its settlement releases it, once.
    bridge.release(path: "/tmp/a.mp3")
    bridge.release(path: "/tmp/a.mp3")
    #expect(bridge.heldGrants == 0)
    #expect(counter.stopped.count == 2)
  }

  @Test func whenDartNeverListensNothingIsKeptOrGranted() {
    let counter = AccessCounter()
    let (bridge, sent) = bridge(counter)
    bridge.drop(urls: [url("early.mp3")])
    bridge.markUnavailable()
    #expect(bridge.pendingDrops == 0)
    #expect(!bridge.accepts)
    for _ in 0..<5 { bridge.drop(urls: [url("a.mp3")]) }
    #expect(bridge.pendingDrops == 0)
    #expect(counter.started.isEmpty)
    #expect(sent().isEmpty)
  }

@Test func deniedStartDoesNotConsumeNextGrantForSamePath() {
  let file = url("same.mp3")
  var attempts = 0
  var stops = 0
  let bridge = FileDropBridge(access: ScopedAccessLedger(
    start: { _ in
      attempts += 1
      return attempts == 2
    },
    stop: { _ in stops += 1 }))
  bridge.drop(urls: [file])
  bridge.drop(urls: [file])

  #expect(bridge.takePending() == [[file.path], [file.path]])
  #expect(bridge.heldGrants == 1)

  bridge.release(path: file.path) // First delivery had no grant.
  #expect(bridge.heldGrants == 1)
  #expect(stops == 0)

  bridge.release(path: file.path) // Second delivery is now done.
  #expect(bridge.heldGrants == 0)
  #expect(stops == 1)
}
}
