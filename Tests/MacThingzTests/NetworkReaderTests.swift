import Darwin
import Testing
@testable import MacThingz

struct NetworkReaderTests {
    /// Compares with the older system function, which counts the same traffic in 32 bits.
    @Test func countsTheSameAsTheSystem() throws {
        func system() -> (received: UInt32, sent: UInt32) {
            var list: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&list) == 0 else { return (0, 0) }
            defer { freeifaddrs(list) }
            var received: UInt32 = 0, sent: UInt32 = 0
            for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
                guard let entry = entry?.pointee, entry.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                      String(cString: entry.ifa_name).hasPrefix("en"), let data = entry.ifa_data else { continue }
                let counters = data.assumingMemoryBound(to: if_data.self).pointee
                received &+= counters.ifi_ibytes
                sent &+= counters.ifi_obytes
            }
            return (received, sent)
        }

        // Traffic goes on in between, so the result has to lie between two system readings.
        let before = system()
        let totals = try #require(NetworkReader.totals())
        let after = system()
        #expect(totals.received > 0)
        #expect(UInt32(truncatingIfNeeded: totals.received) &- before.received <= after.received &- before.received)
        #expect(UInt32(truncatingIfNeeded: totals.sent) &- before.sent <= after.sent &- before.sent)
    }
}
