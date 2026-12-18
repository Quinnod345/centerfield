import CenterFieldCore
import Combine
import dnssd
import Foundation

/// Bonjour announcements can arrive well before macOS has an audio driver.
/// Keep them out of Inventory. Only the live Core Audio device can carry a cable.
@MainActor final class AirPlaySearch: ObservableObject {
    enum Phase: Equatable { case idle, searching, denied, unavailable }
    struct Service: Hashable {
        let name: String
        let type: String
        let interface: UInt32

        // RAOP usually prepends the hardware address. It is not a speaker name.
        var title: String {
            var value = name[...]
            if type.hasPrefix("_raop."), let at = value.firstIndex(of: "@"),
               value[..<at].utf8.count == 12, value[..<at].allSatisfy(\.isHexDigit) {
                value = value[value.index(after: at)...]
            }
            return value.components(separatedBy: .controlCharacters.union(.newlines))
                .joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private var services = Set<Service>()
    private var task: Task<Void, Never>?
    private var session: UUID?
    var active: Bool { phase == .searching }

    // Coalesce labels for presentation only, never to select or restore a receiver.
    func names(in inventory: Inventory) -> [String] {
        let known = inventory.outputs.filter(\.isAirPlay).map(\.name) + inventory.receivers.map(\.name)
        var used = Set(known.map { $0.localizedLowercase })
        return services.map(\.title).sorted().filter { !$0.isEmpty && used.insert($0.localizedLowercase).inserted }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func stop() {
        session = nil
        task?.cancel()
        task = nil
        services.removeAll()
        phase = .idle
    }

    func start(localOnly: Bool) {
        stop()
        let token = UUID()
        session = token
        phase = .searching
        task = Task { [weak self] in
            let events = SpeakerEvents { [weak self] service, added, error in
                guard let self, self.session == token else { return }
                if error != 0 {
                    self.stop()
                    self.phase = Self.failure(error)
                } else if let service {
                    if added { self.services.insert(service) }
                    else { self.services.remove(service) }
                }
            }
            let error = await events.listen(localOnly: localOnly)
            guard let self, self.session == token else { return }
            self.stop()
            if error != 0 { self.phase = Self.failure(error) }
        }
    }

    static func failure(_ code: DNSServiceErrorType) -> Phase {
        code == kDNSServiceErr_PolicyDenied || code == kDNSServiceErr_NoAuth ? .denied : .unavailable
    }

    #if STUDIO_QA
        // The isolated review bundle never asks for a network permission.
        // AirPlaySearchTests exercise the real local-only DNS-SD registrations.
        func preview(denied: Bool = false) {
            stop()
            if denied { phase = .denied; return }
            phase = .searching
            services = [
                .init(name: "Dining room", type: "_airplay._tcp.", interface: 1),
                .init(name: "022B3C4D5E61@Dining room", type: "_raop._tcp.", interface: 1),
                .init(name: "Ceiling pair", type: "_airplay._tcp.", interface: 1)
            ]
        }
    #endif

    deinit { task?.cancel() }
}

@MainActor private final class SpeakerEvents {
    typealias Change = (AirPlaySearch.Service?, Bool, DNSServiceErrorType) -> Void
    let change: Change

    init(_ change: @escaping Change) { self.change = change }

    /// Both registrations and cleanup run on the callback queue. Keep the
    /// callback context alive through deallocation, including partial startup.
    func listen(localOnly: Bool) async -> DNSServiceErrorType {
        var handles = [DNSServiceRef]()
        defer {
            for handle in handles { DNSServiceRefDeallocate(handle) }
            withExtendedLifetime(self) {}
        }
        let scope = localOnly ? kDNSServiceInterfaceIndexLocalOnly : UInt32(kDNSServiceInterfaceIndexAny)
        for type in ["_raop._tcp", "_airplay._tcp"] {
            if Task.isCancelled { return 0 }
            var ref: DNSServiceRef?
            let result = DNSServiceBrowse(&ref, 0, scope, type, "local.", { _, flags, index, code, name, type, _, context in
                guard let context else { return }
                let events = Unmanaged<SpeakerEvents>.fromOpaque(context).takeUnretainedValue()
                let item: AirPlaySearch.Service?
                if code == 0, let name, let type {
                    item = .init(name: String(cString: name), type: String(cString: type), interface: index)
                } else { item = nil }
                let added = flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0
                MainActor.assumeIsolated { events.change(item, added, code) }
            }, Unmanaged.passUnretained(self).toOpaque())
            guard result == 0, let ref else { return result == 0 ? DNSServiceErrorType(kDNSServiceErr_Unknown) : result }
            handles.append(ref)
            let dispatch = DNSServiceSetDispatchQueue(ref, .main)
            if dispatch != 0 { return dispatch }
        }
        try? await Task.sleep(for: .seconds(60))
        return 0
    }
}
