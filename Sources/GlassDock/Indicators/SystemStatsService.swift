import Darwin
import Foundation
import Observation

/// CPU and memory usage, sampled with the Mach kernel APIs (the same source Activity Monitor uses).
@MainActor
@Observable
final class SystemStatsService {
    /// 0...1, averaged over all cores since the previous sample.
    private(set) var cpu: Double = 0
    /// Last 30 CPU samples, oldest first (for the sparkline).
    private(set) var cpuHistory: [Double] = Array(repeating: 0, count: 30)
    private(set) var memoryUsed: UInt64 = 0
    let memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var memoryFraction: Double { memoryTotal == 0 ? 0 : Double(memoryUsed) / Double(memoryTotal) }

    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var previousTicks: (used: UInt64, total: UInt64)?

    func start(interval: TimeInterval) {
        timer?.invalidate()
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: max(0.5, interval), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        timer?.tolerance = 0.2   // let macOS coalesce wake-ups to save energy
    }

    private func sample() {
        if let ticks = Self.cpuTicks() {
            if let prev = previousTicks, ticks.total > prev.total {
                cpu = Double(ticks.used - prev.used) / Double(ticks.total - prev.total)
                cpuHistory.append(cpu)
                if cpuHistory.count > 30 { cpuHistory.removeFirst(cpuHistory.count - 30) }
            }
            previousTicks = ticks
        }
        if let used = Self.memoryUsedBytes() { memoryUsed = used }
    }

    /// Cumulative CPU ticks across all cores. Usage = Δused / Δtotal between two samples.
    private static func cpuTicks() -> (used: UInt64, total: UInt64)? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // cpu_ticks is a C array imported as a tuple: (user, system, idle, nice)
        let user = UInt64(load.cpu_ticks.0), system = UInt64(load.cpu_ticks.1)
        let idle = UInt64(load.cpu_ticks.2), nice = UInt64(load.cpu_ticks.3)
        let used = user + system + nice
        return (used, used + idle)
    }

    /// "Memory Used" as Activity Monitor defines it: app memory + wired + compressed.
    private static func memoryUsedBytes() -> UInt64? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let internalPages = UInt64(stats.internal_page_count), purgeable = UInt64(stats.purgeable_count)
        let appPages = internalPages > purgeable ? internalPages - purgeable : 0   // unsigned: avoid underflow traps
        let pages = appPages + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return pages * UInt64(pageSize)
    }
}
