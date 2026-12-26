import Darwin
import Foundation

/// Total CPU load across all cores, as a fraction from 0 to 1.
struct CPUReader {
    private let host = mach_host_self()
    private var previous: (busy: UInt32, idle: UInt32)?

    /// Load since the last call. The first call has nothing to compare with and returns nil.
    mutating func read() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        // Tick counters are 32-bit and wrap around, hence the overflow-safe operators.
        let (user, system, idle, nice) = info.cpu_ticks
        let busy = user &+ system &+ nice
        defer { previous = (busy, idle) }
        guard let previous else { return nil }

        let busyDelta = Double(busy &- previous.busy)
        let total = busyDelta + Double(idle &- previous.idle)
        return total > 0 ? busyDelta / total : nil
    }
}

struct MemoryUsage {
    var used: UInt64 = 0
    var total: UInt64 = ProcessInfo.processInfo.physicalMemory

    var fraction: Double { total > 0 ? Double(used) / Double(total) : 0 }
}

/// Memory in use, counted the way Activity Monitor does: apps + wired + compressed.
struct MemoryReader {
    private let host = mach_host_self()

    func read() -> MemoryUsage? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let app = UInt64(stats.internal_page_count) - min(UInt64(stats.purgeable_count), UInt64(stats.internal_page_count))
        let pages = app + UInt64(stats.wire_count) + UInt64(stats.compressor_page_count)
        return MemoryUsage(used: pages * UInt64(getpagesize()))
    }
}

/// Network speed in bytes per second over Wi-Fi and Ethernet (every "en" interface).
/// VPN tunnels are left out because their traffic already passes through one of these.
struct NetworkReader {
    private var previous: (received: UInt64, sent: UInt64, time: TimeInterval)?

    mutating func read() -> (download: Double, upload: Double)? {
        guard let totals = Self.totals() else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        defer { previous = (totals.received, totals.sent, now) }

        // Totals drop when an adapter is unplugged; skip that sample.
        guard let previous, now > previous.time,
              totals.received >= previous.received, totals.sent >= previous.sent else { return nil }
        let elapsed = now - previous.time
        return (Double(totals.received - previous.received) / elapsed,
                Double(totals.sent - previous.sent) / elapsed)
    }

    /// Bytes since the Mac started.
    static func totals() -> (received: UInt64, sent: UInt64)? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, UInt32(mib.count), &buffer, &length, nil, 0) == 0 else { return nil }

        var received: UInt64 = 0
        var sent: UInt64 = 0
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    let end = offset + min(Int(header.ifm_msglen), length - offset)
                    if isPhysical(raw[(offset + MemoryLayout<if_msghdr2>.size)..<end]) {
                        received += message.ifm_data.ifi_ibytes
                        sent += message.ifm_data.ifi_obytes
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return (received, sent)
    }

    /// Whether the name is "en" and a number. The name follows the numbers as a `sockaddr_dl`: its length is in
    /// byte 5 and its text starts at byte 8. Looking it up separately would be a system call per interface.
    private static func isPhysical(_ address: Slice<UnsafeRawBufferPointer>) -> Bool {
        let bytes = UnsafeRawBufferPointer(rebasing: address)
        guard bytes.count > 10, bytes[1] == UInt8(AF_LINK), bytes[5] > 2 else { return false }
        return bytes[8] == UInt8(ascii: "e") && bytes[9] == UInt8(ascii: "n")
    }
}
