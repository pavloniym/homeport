import dnssd
import SwiftUI

struct NearbyMac: Identifiable {
    let name: String
    let address: String
    var id: String { address }
}

// Browse only existing macOS services. Homeport never advertises a service or opens a listener.
// All DNS-SD callbacks and teardown run on the main queue.
@MainActor
final class Discovery: ObservableObject {
    @Published private(set) var devices: [NearbyMac] = []
    @Published private(set) var message: String?
    private var browsers: [DNSServiceRef] = []
    private var records: [Record: Lookup] = [:]
    private var interfaces: [Interface] = []

    private struct Record: Hashable {
        let index: UInt32
        let name: String
        let type: String
    }

    private struct Lookup {
        let service: DNSServiceRef
        var query: DNSServiceRef?
        var addresses = Set<String>()

        func cancel() {
            if let query { DNSServiceRefDeallocate(query) }
            DNSServiceRefDeallocate(service)
        }
    }

    func start() {
        stop()
        message = nil
        interfaces = Interface.active()
        guard !interfaces.isEmpty else {
            message = "Подключитесь к Wi-Fi или Ethernet с локальным IPv4."
            return
        }
        for adapter in interfaces where adapter.index != 0 {
            for type in ["_rfb._tcp", "_ssh._tcp"] {
                var ref: DNSServiceRef?
                let result = DNSServiceBrowse(&ref, 0, adapter.index, type, "local.", {
                    _, flags, index, error, name, type, _, context in
                    guard let context else { return }
                    let owner = Unmanaged<Discovery>.fromOpaque(context).takeUnretainedValue()
                    guard error == 0, let name, let type else {
                        owner.unavailable()
                        return
                    }
                    let key = Record(index: index, name: String(cString: name), type: String(cString: type))
                    owner.browse(key, added: flags & UInt32(kDNSServiceFlagsAdd) != 0)
                }, Unmanaged.passUnretained(self).toOpaque())
                if let ref = schedule(ref, result: result) { browsers.append(ref) }
            }
        }
    }

    func stop() {
        browsers.forEach(DNSServiceRefDeallocate)
        browsers.removeAll()
        records.values.forEach { $0.cancel() }
        records.removeAll()
        devices.removeAll()
    }

    deinit {
        browsers.forEach(DNSServiceRefDeallocate)
        records.values.forEach { $0.cancel() }
    }

    private func unavailable() {
        message = "Поиск недоступен. Проверьте разрешение «Локальная сеть» для Homeport."
    }

    private func schedule(_ ref: DNSServiceRef?, result: DNSServiceErrorType) -> DNSServiceRef? {
        guard result == 0, let ref else {
            unavailable()
            return nil
        }
        guard DNSServiceSetDispatchQueue(ref, .main) == 0 else {
            DNSServiceRefDeallocate(ref)
            unavailable()
            return nil
        }
        return ref
    }

    private func browse(_ key: Record, added: Bool) {
        guard added else {
            records.removeValue(forKey: key)?.cancel()
            update()
            return
        }
        guard records[key] == nil, records.count < 64, key.index != 0,
              interfaces.contains(where: { $0.index == key.index }) else { return }
        var ref: DNSServiceRef?
        let result = DNSServiceResolve(&ref, UInt32(kDNSServiceFlagsForceMulticast), key.index,
                                       key.name, key.type, "local.", {
            service, _, _, error, _, target, port, _, _, context in
            guard error == 0, let service, let target, let context else { return }
            let owner = Unmanaged<Discovery>.fromOpaque(context).takeUnretainedValue()
            guard let record = owner.records.first(where: { $0.value.service == service })?.key else { return }
            owner.resolve(record, host: String(cString: target), port: UInt16(bigEndian: port))
        }, Unmanaged.passUnretained(self).toOpaque())
        if let ref = schedule(ref, result: result) { records[key] = Lookup(service: ref) }
    }

    private func resolve(_ key: Record, host: String, port: UInt16) {
        if let old = records[key]?.query { DNSServiceRefDeallocate(old) }
        records[key]?.query = nil
        records[key]?.addresses.removeAll()
        update()
        guard host.lowercased().hasSuffix(".local."),
              port == (key.type.hasPrefix("_rfb.") ? 5900 : 22) else { return }
        var ref: DNSServiceRef?
        let result = DNSServiceGetAddrInfo(&ref, UInt32(kDNSServiceFlagsForceMulticast), key.index,
                                           UInt32(kDNSServiceProtocol_IPv4), host, {
            query, flags, index, error, _, address, _, context in
            guard error == 0, let query, let context, let address, let ip = LAN.numeric(address),
                  let value = LAN.privateAddress(ip) else { return }
            let owner = Unmanaged<Discovery>.fromOpaque(context).takeUnretainedValue()
            guard let record = owner.records.first(where: { $0.value.query == query })?.key, index == record.index,
                  !owner.interfaces.contains(where: { $0.address == ip }),
                  owner.interfaces.contains(where: { $0.index == index && $0.contains(value) }) else { return }
            if flags & UInt32(kDNSServiceFlagsAdd) != 0 {
                owner.records[record]?.addresses.insert(ip)
            } else {
                owner.records[record]?.addresses.remove(ip)
            }
            owner.update()
        }, Unmanaged.passUnretained(self).toOpaque())
        records[key]?.query = schedule(ref, result: result)
    }

    private func update() {
        var found: [String: NearbyMac] = [:]
        for (key, lookup) in records {
            for address in lookup.addresses {
                let name = key.name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
                let device = NearbyMac(name: String(name), address: address)
                if found[address] == nil || key.type.hasPrefix("_rfb.") { found[address] = device }
            }
        }
        devices = found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
