import AppKit

/// Looks at the drag pasteboard every millisecond while a drag is starting, because the first address can be gone in five.
/// All of it stays on the main thread: AppKit reads the same pasteboard there, and doing so from two threads at once crashes.
@MainActor
public final class FirstLook {
    /// The first address this drag put on the pasteboard. Kept until the next click.
    public private(set) var address: String?

    /// True once there is an address, or the drag has been going long enough to know that it won't have one.
    /// Anything slow has to wait for this, or it could hold up the main thread while the address comes and goes.
    public var isSettled: Bool { address != nil || changedAt.map { Self.now - $0 > 0.05 } ?? false }

    /// The drag has begun, but it isn't settled yet.
    public var isWaiting: Bool { changedAt != nil && !isSettled }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    private let pasteboard: NSPasteboard
    private var countBefore = 0
    private var changedAt: Double?
    private var timer: DispatchSourceTimer?

    public init(_ pasteboard: NSPasteboard = NSPasteboard(name: .drag)) { self.pasteboard = pasteboard }

    /// `count` is the pasteboard's change count from before the drag.
    public func start(after count: Int) {
        forget()
        countBefore = count
        let giveUp = Self.now + 3
        let timer = DispatchSource.makeTimerSource(flags: .strict, queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(1), leeway: .nanoseconds(0))
        timer.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.look()
                if Self.now > giveUp { self?.stop() }
            }
        }
        timer.resume()
        self.timer = timer
    }

    public func look() {
        guard !isSettled else { return stop() }
        if changedAt == nil {
            guard pasteboard.changeCount != countBefore else { return }
            changedAt = Self.now
        }
        // The change shows up slightly before the address does.
        address = pasteboard.string(forType: .URL)
        if address != nil { stop() }
    }

    public func stop() {
        timer?.cancel()
        timer = nil
    }

    public func forget() {
        stop()
        address = nil
        changedAt = nil
    }
}
