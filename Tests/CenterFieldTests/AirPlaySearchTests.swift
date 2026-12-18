import dnssd
import XCTest
@testable import CenterField
@testable import CenterFieldCore

@MainActor final class AirPlaySearchTests: XCTestCase {
    func testServiceNamesAreDisplayOnly() {
        func title(_ value: String, type: String = "_raop._tcp.") -> String {
            AirPlaySearch.Service(name: value, type: type, interface: 9).title
        }
        XCTAssertEqual(title("022b3C4D5E61@Living room"), "Living room")
        XCTAssertEqual(title("Work @ Home"), "Work @ Home")
        XCTAssertEqual(title("123456789xyz@Home"), "123456789xyz@Home")
        XCTAssertEqual(title("022b3C4D5E61@Speaker", type: "_airplay._tcp."), "022b3C4D5E61@Speaker")
        XCTAssertEqual(title("022B3C4D5E61@  Théâtre\nLeft  "), "Théâtre Left")
        XCTAssertEqual(title("022B3C4D5E61@  "), "")
    }

    func testDenialAndDiscoveryFailureHaveDifferentRecovery() {
        XCTAssertEqual(AirPlaySearch.failure(Int32(kDNSServiceErr_PolicyDenied)), .denied)
        XCTAssertEqual(AirPlaySearch.failure(Int32(kDNSServiceErr_NoAuth)), .denied)
        XCTAssertEqual(AirPlaySearch.failure(Int32(kDNSServiceErr_ServiceNotRunning)), .unavailable)
        let search = AirPlaySearch()
        XCTAssertEqual(search.phase, .idle)
        XCTAssertTrue(search.names(in: Inventory()).isEmpty)
    }

    // Only publish to same-host clients. Reserve a loopback port without
    // listening or connecting to any receiver. Exercise the actual DNS-SD daemon.
    func testLiveAnnouncementsMergeWithdrawAndHandOffToHAL() async throws {
        let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(socket, 0)
        defer { Darwin.close(socket) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        try withUnsafeMutablePointer(to: &addr) { ptr in
            try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { p in
                guard Darwin.bind(socket, p, length) == 0, Darwin.getsockname(socket, p, &length) == 0 else {
                    throw FieldError("Could not reserve a loopback port.")
                }
            }
        }
        func add(_ name: String, type: String) throws -> DNSServiceRef {
            var handle: DNSServiceRef?
            let status = DNSServiceRegister(&handle, 0, kDNSServiceInterfaceIndexLocalOnly, name, type,
                                            "local.", "localhost.", addr.sin_port, 0, nil, nil, nil)
            guard status == 0, let handle else { throw FieldError("Could not post a local announcement (\(status)).") }
            return handle
        }
        func expect(_ condition: () -> Bool, line: UInt = #line) async throws {
            let deadline = ContinuousClock.now + .seconds(4)
            while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertTrue(condition(), line: line)
        }

        let speaker = "Test Studio " + UUID().uuidString.prefix(8)
        let search = AirPlaySearch()
        defer { search.stop() }
        let before = Inventory()
        search.start(localOnly: true)
        let first = try add("022B3C4D5E61@" + speaker, type: "_raop._tcp")
        var firstLive = true
        defer { if firstLive { DNSServiceRefDeallocate(first) } }
        try await expect { search.names(in: before).contains(speaker) }
        let second = try add(speaker, type: "_airplay._tcp")
        var secondLive = true
        defer { if secondLive { DNSServiceRefDeallocate(second) } }
        let sentinel = speaker + " extra"
        let marker = try add(sentinel, type: "_airplay._tcp")
        defer { DNSServiceRefDeallocate(marker) }
        try await expect { search.names(in: before).contains(sentinel) }
        XCTAssertEqual(search.names(in: before).filter { $0 == speaker }.count, 1)
        XCTAssertTrue(before.outputs.isEmpty)
        let connected = AudioDeviceSummary(id: 3, uid: "routed", name: speaker.uppercased(),
                                           outputChannelCount: 2, speakerMap: .fallback(channelCount: 2),
                                           sampleRate: 44100, transport: .airPlay)
        XCTAssertFalse(search.names(in: Inventory(outputs: [connected])).contains(speaker))
        DNSServiceRefDeallocate(first)
        firstLive = false
        search.stop()
        XCTAssertEqual(search.phase, .idle)
        XCTAssertTrue(search.names(in: before).isEmpty)
        for _ in 0..<8 { search.start(localOnly: true); search.stop() }
        search.start(localOnly: true)
        try await expect { search.names(in: before).contains(speaker) }
        DNSServiceRefDeallocate(second)
        secondLive = false
        try await expect { !search.names(in: before).contains(speaker) }
        XCTAssertTrue(search.names(in: before).contains(sentinel))
        search.stop()
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(search.phase, .idle)
        XCTAssertTrue(search.names(in: before).isEmpty)
    }
}
