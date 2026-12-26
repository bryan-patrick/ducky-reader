import Darwin
import Foundation
import IOKit

struct ResourceUsageSnapshot {
    let cpuPercent: Double?
    let gpuPercent: Double?

    var text: String {
        let cpu = cpuPercent.map { String(format: "%.1f%%", $0) } ?? "—"
        let gpu = gpuPercent.map { String(format: "~%.1f%%", $0) } ?? "unavailable"
        return "Ducky CPU \(cpu)  ·  GPU \(gpu)"
    }
}

private final class ResourceUsageSampler {
    private struct Counters {
        let time: TimeInterval
        let cpu: TimeInterval?
        let gpu: [UInt64: UInt64]?
    }
    private var previous: Counters?
    private let creatorPrefix = "pid \(getpid()),"

    func sample() -> ResourceUsageSnapshot {
        let current = Counters(time: ProcessInfo.processInfo.systemUptime, cpu: cpuTime(), gpu: gpuTimes())
        defer { previous = current }
        guard let previous, current.time > previous.time else {
            return ResourceUsageSnapshot(cpuPercent: nil, gpuPercent: nil)
        }
        let elapsed = current.time - previous.time
        var cpuPercent: Double?
        if let cpu = current.cpu, let old = previous.cpu, cpu >= old {
            // Activity Monitor's scale: one fully occupied CPU core is 100%.
            cpuPercent = (cpu - old) / elapsed * 100
        }
        var gpuPercent: Double?
        if let gpu = current.gpu, let old = previous.gpu {
            var elapsedGPU = 0.0
            var hasBaseline = false
            for (id, time) in gpu {
                // Queue lifetimes and counter resets must not produce spikes.
                guard let baseline = old[id], time >= baseline else { continue }
                elapsedGPU += Double(time - baseline)
                hasBaseline = true
            }
            if hasBaseline { gpuPercent = elapsedGPU / 1_000_000_000 / elapsed * 100 }
        }
        return ResourceUsageSnapshot(cpuPercent: cpuPercent, gpuPercent: gpuPercent)
    }

    private func cpuTime() -> TimeInterval? {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return nil }
        return Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000
            + Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000
    }

    private func gpuTimes() -> [UInt64: UInt64]? {
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(accelerators) }
        var times: [UInt64: UInt64] = [:]
        while case let accelerator = IOIteratorNext(accelerators), accelerator != 0 {
            defer { IOObjectRelease(accelerator) }
            var clients: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(accelerator, kIOServicePlane,
                                               IOOptionBits(kIORegistryIterateRecursively), &clients) == KERN_SUCCESS else { continue }
            defer { IOObjectRelease(clients) }
            while case let client = IOIteratorNext(clients), client != 0 {
                defer { IOObjectRelease(client) }
                guard let creator = IORegistryEntryCreateCFProperty(client, "IOUserClientCreator" as CFString,
                                                                   kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
                      creator.hasPrefix(creatorPrefix),
                      let usage = IORegistryEntryCreateCFProperty(client, "AppUsage" as CFString,
                                                                 kCFAllocatorDefault, 0)?.takeRetainedValue() as? [[String: Any]] else { continue }
                // These optional driver counters are cumulative nanoseconds.
                // Missing counters mean unavailable, rather than zero GPU use.
                let counters = usage.compactMap { ($0["accumulatedGPUTime"] as? NSNumber)?.uint64Value }
                guard !counters.isEmpty else { continue }
                var id: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(client, &id) == KERN_SUCCESS else { continue }
                times[id] = counters.reduce(0, +)
            }
        }
        return times.isEmpty ? nil : times
    }
}

@MainActor
final class ResourceUsageMonitor {
    private let queue = DispatchQueue(label: "reader.resource-usage", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var generation = 0

    func start(onUpdate: @escaping @MainActor (ResourceUsageSnapshot) -> Void) {
        stop()
        let session = generation
        let sampler = ResourceUsageSampler()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .seconds(1), leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in
            let snapshot = sampler.sample()
            DispatchQueue.main.async {
                guard let self, self.generation == session else { return }
                onUpdate(snapshot)
            }
        }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        generation += 1
        timer?.cancel()
        timer = nil
    }

    deinit { timer?.cancel() }
}
