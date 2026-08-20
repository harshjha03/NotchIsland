import AppKit
import Darwin

/// CPU / RAM / network stats via mach + getifaddrs — no permissions.
/// The poller runs ONLY while the stats widget is visible (start/stop from
/// the widget's onAppear/onDisappear), keeping idle cost at zero.
@MainActor
final class StatsService: ObservableObject {
    @Published var cpuPercent = 0.0
    @Published var memUsedGB = 0.0
    @Published var netDownBps = 0.0
    @Published var netUpBps = 0.0

    let memTotalGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

    private var timer: Timer?
    private var prevTicks: (busy: UInt64, total: UInt64)?
    private var prevNet: (rx: UInt64, tx: UInt64, at: TimeInterval)?

    func start() {
        guard timer == nil else { return }
        tick()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
            MainActor.assumeIsolated { [weak self] in self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        prevTicks = nil
        prevNet = nil
    }

    private func tick() {
        if let ticks = Self.cpuTicks() {
            if let prev = prevTicks, ticks.total > prev.total {
                cpuPercent = 100 * Double(ticks.busy - prev.busy) / Double(ticks.total - prev.total)
            }
            prevTicks = ticks
        }
        memUsedGB = Self.memUsedBytes() / 1_073_741_824
        let net = Self.netBytes()
        let now = Date.timeIntervalSinceReferenceDate
        if let prev = prevNet, now > prev.at, net.rx >= prev.rx, net.tx >= prev.tx {
            let dt = now - prev.at
            netDownBps = Double(net.rx - prev.rx) / dt
            netUpBps = Double(net.tx - prev.tx) / dt
        }
        prevNet = (net.rx, net.tx, now)
    }

    private static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let user = UInt64(info.cpu_ticks.0), sys = UInt64(info.cpu_ticks.1)
        let idle = UInt64(info.cpu_ticks.2), nice = UInt64(info.cpu_ticks.3)
        return (user + sys + nice, user + sys + nice + idle)
    }

    private static func memUsedBytes() -> Double {
        var vm = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return 0 }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let pages = UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return Double(pages * UInt64(pageSize))
    }

    private static func netBytes() -> (rx: UInt64, tx: UInt64) {
        var addrs: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addrs) == 0 else { return (0, 0) }
        defer { freeifaddrs(addrs) }
        var rx: UInt64 = 0, tx: UInt64 = 0
        var cursor = addrs
        while let ifa = cursor?.pointee {
            defer { cursor = ifa.ifa_next }
            guard ifa.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  let data = ifa.ifa_data,
                  String(cString: ifa.ifa_name).hasPrefix("en")
            else { continue }
            // ponytail: 32-bit interface counters wrap; the tick guard above
            // just skips one sample when they do.
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            rx += UInt64(stats.ifi_ibytes)
            tx += UInt64(stats.ifi_obytes)
        }
        return (rx, tx)
    }
}
