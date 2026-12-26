import Foundation

enum ReadingMode: Int {
    case captions, definitions, combined

    var includesCaptions: Bool { self != .definitions }
    var includesDefinitions: Bool { self != .captions }
}

enum WordSpeed: Int {
    case slow, medium, fast

    func animationDuration(interval: TimeInterval) -> TimeInterval {
        switch self {
        case .slow: return 1.2
        case .medium: return 0.65
        case .fast: return min(0.25, max(0.04, interval * 0.75))
        }
    }
}

private struct WordArrivalRate {
    private var arrivals: [(time: TimeInterval, count: Int)] = []
    private var startedAt: TimeInterval?
    private var lastArrival: TimeInterval?
    private var lastUpdate: TimeInterval?
    private var observedRate = 2.5
    private(set) var smoothedRate = 2.5

    mutating func record(count: Int, now: TimeInterval) {
        guard count > 0 else { return }
        if lastArrival == nil || now - lastArrival! > 5 {
            arrivals.removeAll()
            startedAt = now
        }
        lastArrival = now
        arrivals.append((now, count))
        if arrivals.count > 1024 { arrivals.removeFirst(arrivals.count - 1024) }
    }

    mutating func update(now: TimeInterval, backlog: Int) -> Double {
        arrivals.removeAll { now - $0.time > 5 }
        if !arrivals.isEmpty {
            let window = min(5, max(1, now - (startedAt ?? now) + 1))
            observedRate = Double(arrivals.reduce(0) { $0 + $1.count }) / window
        }
        let elapsed = max(0, now - (lastUpdate ?? now))
        lastUpdate = now
        // Match the recent input average, with gentle catch-up for a backlog.
        let target = min(60, max(1, observedRate + Double(max(0, backlog - 1)) / 5))
        smoothedRate += (target - smoothedRate) * (1 - exp(-elapsed / 1.5))
        return smoothedRate
    }

    mutating func resume(now: TimeInterval) {
        arrivals.removeAll()
        startedAt = nil
        lastArrival = nil
        lastUpdate = now
    }
}

// Timed FIFO: the screen reader can keep watching while the user reads a
// slower presentation. Queue bounds prevent long sessions growing memory.
struct ReadingQueue<Item: Equatable> {
    private(set) var pending: [Item] = []
    private var displayedAt: TimeInterval?
    var maximumCount = 96

    init(maximumCount: Int = 96) { self.maximumCount = max(1, maximumCount) }

    mutating func append(_ item: Item) {
        guard pending.last != item else { return }
        pending.append(item)
        if pending.count > maximumCount { pending.removeFirst(pending.count - maximumCount) }
    }

    mutating func next(now: TimeInterval, interval: TimeInterval) -> Item? {
        guard !pending.isEmpty else { return nil }
        if let displayedAt, now - displayedAt < interval { return nil }
        displayedAt = now
        return pending.removeFirst()
    }

    mutating func deferNext(now: TimeInterval) { displayedAt = now }
    mutating func take(_ count: Int) -> [Item] {
        let items = Array(pending.prefix(max(0, count)))
        pending.removeFirst(items.count)
        return items
    }
    mutating func reset() { pending.removeAll(); displayedAt = nil }
}

struct DefinitionFeed {
    private var queue = ReadingQueue<WordDefinition>(maximumCount: 256)
    private var currentChunkID: Int?
    private var known = Set<String>()
    private var arrivalRate = WordArrivalRate()
    private var fastLastTick: TimeInterval?
    private var fastCredit = 0.0
    private(set) var visible: [WordDefinition] = []
    private(set) var displayInterval: TimeInterval = 1.6
    var pendingCount: Int { queue.pending.count }

    mutating func append(_ definitions: [WordDefinition], chunkID: Int = 0,
                         now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard !definitions.isEmpty else { return }
        if currentChunkID != chunkID {
            currentChunkID = chunkID
            known.removeAll(keepingCapacity: true)
        }
        var added = 0
        for definition in definitions where !known.contains(definition.key) {
            known.insert(definition.key)
            var grouped = definition
            grouped.chunkID = chunkID
            queue.append(grouped)
            added += 1
        }
        arrivalRate.record(count: added, now: now)
    }

    @discardableResult
    mutating func advance(now: TimeInterval, speed: WordSpeed) -> Bool {
        let rate = arrivalRate.update(now: now, backlog: pendingCount)
        switch speed {
        case .slow: displayInterval = 4
        case .medium: displayInterval = 1.6
        case .fast: displayInterval = 1 / rate
        }
        if speed == .fast {
            guard pendingCount > 0 else {
                fastLastTick = nil
                fastCredit = 0
                return false
            }
            if let last = fastLastTick {
                fastCredit += min(0.5, max(0, now - last)) * rate
            } else { fastCredit = 1 }
            fastLastTick = now
            let count = min(pendingCount, min(32, Int(fastCredit)))
            guard count > 0 else { return false }
            fastCredit -= Double(count)
            visible.append(contentsOf: queue.take(count))
        } else {
            fastLastTick = nil
            fastCredit = 0
            guard let next = queue.next(now: now, interval: displayInterval) else { return false }
            visible.append(next)
        }
        if visible.count > 20 { visible.removeFirst(visible.count - 20) }
        return true
    }

    func lines(limit: Int) -> [WordDefinition] { Array(visible.suffix(max(1, limit))) }
    mutating func deferNext(now: TimeInterval) {
        queue.deferNext(now: now)
        arrivalRate.resume(now: now)
        fastLastTick = nil
        fastCredit = 0
    }
    mutating func reset() { self = DefinitionFeed() }
}
