import Darwin
import Foundation

struct Interface: Identifiable {
    let id: String
    let address: String
    let mask: UInt32
    let mac: String
    var index: UInt32 { if_nametoindex(id) }

    func contains(_ target: UInt32) -> Bool {
        guard let own = LAN.privateAddress(address), target != own else { return false }
        let network = own & mask
        return target & mask == network && target != network && target != (network | ~mask)
    }

    static func active() -> [Interface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var addresses = [String: (String, UInt32)]()
        var hardware = [String: String]()
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            let flags = UInt32(IFF_UP | IFF_RUNNING | IFF_BROADCAST)
            guard interface.ifa_flags & flags == flags, let address = interface.ifa_addr else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en"), name.count > 2, name.dropFirst(2).allSatisfy(\.isNumber) else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                guard let netmask = interface.ifa_netmask else { continue }
                let mask = UInt32(bigEndian: UnsafeRawPointer(netmask).assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr.s_addr)
                let hostBits = ~mask
                guard mask != 0, hostBits & (hostBits &+ 1) == 0 else { continue }
                if let ip = LAN.numeric(address), LAN.privateAddress(ip) != nil {
                    addresses[name] = (ip, mask)
                }
            case AF_LINK:
                let link = UnsafeRawPointer(address).assumingMemoryBound(to: sockaddr_dl.self).pointee
                guard link.sdl_alen == 6, let start = MemoryLayout<sockaddr_dl>.offset(of: \.sdl_data) else { continue }
                let offset = start + Int(link.sdl_nlen)
                guard offset + 6 <= Int(link.sdl_len) else { continue }
                let bytes = UnsafeRawBufferPointer(start: address, count: Int(link.sdl_len))
                hardware[name] = bytes[offset..<(offset + 6)].map { String(format: "%02X", $0) }.joined(separator: ":")
            default: break
            }
        }
        return addresses.sorted { $0.key < $1.key }.map {
            Interface(id: $0.key, address: $0.value.0, mask: $0.value.1, mac: hardware[$0.key] ?? "")
        }
    }
}

enum LAN {
    static func numeric(_ address: UnsafePointer<sockaddr>) -> String? {
        guard Int32(address.pointee.sa_family) == AF_INET else { return nil }
        var ip = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &ip, socklen_t(ip.count),
                          nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: ip)
    }

    static func privateAddress(_ host: String) -> UInt32? {
        guard (7...15).contains(host.utf8.count), host.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) else {
            return nil
        }
        var address = in_addr()
        guard inet_pton(AF_INET, host, &address) == 1 else { return nil }
        let value = UInt32(bigEndian: address.s_addr)
        guard value >> 24 == 10 || value >> 20 == 0xac1 || value >> 16 == 0xc0a8 else { return nil }
        return value
    }

    static func directInterface(for host: String) async throws -> Interface {
        let interfaces = Interface.active()
        guard let target = privateAddress(host), !interfaces.contains(where: { $0.address == host }),
              interfaces.contains(where: { $0.contains(target) }) else {
            throw HomeportError("Укажите адрес другого Mac в той же подсети Wi-Fi или Ethernet.")
        }

        // A more specific route (e.g. a VPN) can override a directly connected subnet.
        let route = Process()
        route.executableURL = URL(fileURLWithPath: "/sbin/route")
        route.arguments = ["-n", "get", "-inet", host]
        route.environment = ["LC_ALL": "C"]
        let output = Pipe()
        route.standardOutput = output
        route.standardError = FileHandle.nullDevice
        try route.run()
        let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .split(whereSeparator: \.isNewline).map { String($0).trimmed }
        route.waitUntilExit()
        try Task.checkCancellation()
        guard route.terminationStatus == 0, let flags = lines.first(where: { $0.hasPrefix("flags:") }),
              flags.contains("UP"), !["GATEWAY", "REJECT", "BLACKHOLE", "LOCAL"].contains(where: flags.contains),
              let adapter = interfaces.first(where: { $0.contains(target) && lines.contains("interface: \($0.id)") }),
              adapter.index != 0 else {
            throw HomeportError("Нет прямого маршрута к этому Mac. Проверьте локальную сеть и настройки VPN.")
        }
        return adapter
    }
}
