import Synchronization

/// Lock-free ring buffer for exactly one producer thread and one consumer thread.
final class SampleRing: @unchecked Sendable {
    private let storage: UnsafeMutablePointer<Float>
    let capacity: Int
    // Total samples ever written and read; the difference is the fill level.
    private let written = Atomic<Int>(0)
    private let consumed = Atomic<Int>(0)

    init(capacity: Int) {
        self.capacity = capacity
        storage = .allocate(capacity: capacity)
        storage.initialize(repeating: 0, count: capacity)
    }

    deinit { storage.deallocate() }

    var count: Int { written.load(ordering: .acquiring) - consumed.load(ordering: .acquiring) }

    /// Producer. Appends up to `count` samples and returns how many fitted.
    func write(count: Int, _ sample: (Int) -> Float) -> Int {
        let position = written.load(ordering: .relaxed)
        let accepted = min(count, capacity - (position - consumed.load(ordering: .acquiring)))
        for i in 0..<accepted { storage[(position + i) % capacity] = sample(i) }
        written.store(position + accepted, ordering: .releasing)
        return accepted
    }

    /// Consumer. Hands over up to `count` samples and returns how many there were.
    func read(count: Int, _ body: (Int, Float) -> Void) -> Int {
        let position = consumed.load(ordering: .relaxed)
        let available = min(count, written.load(ordering: .acquiring) - position)
        for i in 0..<available { body(i, storage[(position + i) % capacity]) }
        consumed.store(position + available, ordering: .releasing)
        return available
    }
}
