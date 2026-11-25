import Foundation

/// Runs numbered commands in number order, whatever order they arrive in.
///
/// The platform hands each host call to its own task, so two calls made in
/// order (play, then pause) can reach native code swapped. The app therefore
/// numbers every command (`session`, `seq`: 0, 1, 2, ... in the order it
/// makes them) and the adapter submits each one here before starting it. A
/// command whose predecessors have not all arrived waits; when the gap fills,
/// the waiting ones run in order. The work closures only enqueue onto the
/// controller's queue (they never block), so they run under the lock: no two
/// submissions can interleave and the queue sees the numbers in order.
///
/// A new `session` (the app restarted its Dart side; later than any seen)
/// starts the numbering over and drops what waited under the old one; a
/// command of an older session, or a number already run, is ignored.
public final class CommandSequencer: @unchecked Sendable {
    private let lock = NSLock()
    private var session = Int64.min
    private var next: Int64 = 0
    private var waiting: [Int64: () -> Void] = [:]

    public init() {}

    public func submit(session: Int64, seq: Int64, _ work: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        if session > self.session {
            self.session = session
            next = 0
            waiting.removeAll()
        }
        guard session == self.session, seq >= next, waiting[seq] == nil else { return }
        waiting[seq] = work
        while let ready = waiting.removeValue(forKey: next) {
            next += 1
            ready()
        }
    }
}
