/// What a drag held while it was still going on. Firefox hands its data over only when asked and forgets all of it
/// the moment the button is released, so a drop that never arrives has to be read before that.
public struct EarlyLook {
    private var payload: DropPayload?
    private var count = -1

    public init() {}

    /// `count` is the pasteboard's change count, which tells one drag from the next.
    public mutating func keep(_ payload: DropPayload, count: Int) {
        self.payload = payload
        self.count = count
    }

    public mutating func forget() { self = EarlyLook() }

    /// The late reading, unless it lost something the early one had.
    public func fuller(than late: DropPayload, count: Int) -> DropPayload {
        guard let payload, count == self.count else { return late }
        let lostPicture = late.images.isEmpty && !payload.images.isEmpty
        return late.isEmpty || lostPicture ? payload : late
    }
}
