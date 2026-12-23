import Darwin
import Foundation
import Network

struct Services {
    let screen: Bool
    let ssh: Bool
    var available: Bool { screen || ssh }

    static func check(_ address: String) async -> Self {
        async let screen = reachable(address, port: 5900)
        async let ssh = reachable(address, port: 22)
        return await Services(screen: screen, ssh: ssh)
    }

    private static func reachable(_ address: String, port: NWEndpoint.Port) async -> Bool {
        let connection = NWConnection(host: .init(address), port: port, using: .tcp)
        let (stream, result) = AsyncStream<Bool>.makeStream()
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: result.yield(true)
            case .failed, .cancelled: result.finish()
            default: break
            }
        }
        let timeout = Task {
            try? await Task.sleep(for: .seconds(4))
            result.finish()
        }
        defer {
            timeout.cancel()
            connection.cancel()
            result.finish()
        }
        connection.start(queue: .global(qos: .utility))
        for await success in stream { return success }
        return false
    }
}

struct Interface: Identifiable {
    let id: String
    let address: String
    let mac: String
    var isVPN: Bool { id.hasPrefix("utun") }

    static func active() -> [Interface] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(first) }
        var addresses = [String: String]()
        var hardware = [String: String]()
        for item in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = item.pointee
            guard interface.ifa_flags & UInt32(IFF_UP) != 0, let address = interface.ifa_addr else { continue }
            let name = String(cString: interface.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("utun") else { continue }
            switch Int32(address.pointee.sa_family) {
            case AF_INET:
                var ip = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                guard getnameinfo(address, socklen_t(address.pointee.sa_len), &ip, socklen_t(ip.count),
                                  nil, 0, NI_NUMERICHOST) == 0 else { continue }
                let value = String(cString: ip)
                if StationProfile.validHost(value) { addresses[name] = value }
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
            Interface(id: $0.key, address: $0.value, mac: hardware[$0.key] ?? "")
        }
    }
}

struct HomeportError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Wake {
    static func send(_ profile: StationProfile) async throws {
        guard profile.problem == nil, let bytes = profile.macBytes else {
            throw HomeportError("Проверьте параметры пробуждения.")
        }
        switch profile.wake {
        case .none:
            throw HomeportError("Пробуждение отключено.")
        case .lan:
            let packet = [UInt8](repeating: 0xff, count: 6) + Array(repeating: bytes, count: 16).flatMap { $0 }
            try broadcast(packet)
        case .relay:
            try await relay(profile)
        }
    }

    private static func broadcast(_ packet: [UInt8]) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw HomeportError("Не удалось открыть UDP-сокет.") }
        defer { close(fd) }
        var enabled: Int32 = 1
        guard setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &enabled, socklen_t(MemoryLayout.size(ofValue: enabled))) == 0 else {
            throw HomeportError("Система запретила широковещательную отправку.")
        }
        var destination = sockaddr_in()
        destination.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        destination.sin_family = sa_family_t(AF_INET)
        destination.sin_port = UInt16(9).bigEndian
        destination.sin_addr.s_addr = INADDR_BROADCAST
        let sent = withUnsafePointer(to: &destination) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                packet.withUnsafeBytes { bytes in
                    sendto(fd, bytes.baseAddress, bytes.count, 0, address, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else {
            throw HomeportError("Пакет не отправлен. Проверьте подключение и разрешение «Локальная сеть».")
        }
    }

    private static func relay(_ profile: StationProfile) async throws {
        let ssh = Process()
        ssh.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        // Only a validated six-byte MAC ever enters the remote shell command.
        ssh.arguments = [
            "-T", "-o", "BatchMode=yes", "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=6",
            "-o", "ClearAllForwardings=yes", "-o", "ForwardAgent=no", "--", profile.relay, "wakeonlan", profile.mac
        ]
        ssh.standardInput = FileHandle.nullDevice
        ssh.standardOutput = FileHandle.nullDevice
        ssh.standardError = FileHandle.nullDevice
        try ssh.run()
        defer { if ssh.isRunning { ssh.terminate() } }
        for _ in 0..<75 {
            if !ssh.isRunning {
                switch ssh.terminationStatus {
                case 0: return
                case 255: throw HomeportError("Нет доступа к SSH-серверу. Проверьте сеть, ключ и known_hosts.")
                default: throw HomeportError("Сервер не отправил пакет. Проверьте команду wakeonlan на нём.")
                }
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw HomeportError("SSH-сервер не ответил за 15 секунд.")
    }
}
