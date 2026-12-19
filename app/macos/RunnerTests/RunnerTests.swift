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

struct ScopedAccessLedgerTests {
  @Test func everyStartHasExactlyOneStop() {
    var started: [String] = []
    var stopped: [String] = []
    var ledger = ScopedAccessLedger(
      start: { started.append($0.path); return $0.lastPathComponent != "denied.mp3" },
      stop: { stopped.append($0.path) })
    let one = URL(fileURLWithPath: "/tmp/one.mp3")
    let denied = URL(fileURLWithPath: "/tmp/denied.mp3")
    ledger.acquire(one)
    ledger.acquire(one)
    ledger.acquire(denied)
    #expect(ledger.heldPaths == ["/tmp/one.mp3"])
    ledger.release("/tmp/one.mp3")
    #expect(stopped == ["/tmp/one.mp3"])
    ledger.release("/tmp/one.mp3")
    #expect(stopped == ["/tmp/one.mp3", "/tmp/one.mp3"])
    #expect(ledger.heldPaths.isEmpty)
    // Releasing again, a path never held, or one whose access was denied.
    ledger.release("/tmp/one.mp3")
    ledger.release("/tmp/denied.mp3")
    ledger.release("/tmp/unknown.mp3")
    #expect(stopped.count == 2)
    #expect(started.count == 3)
  }
}
