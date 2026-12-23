import Darwin
import Foundation
import Network

struct Services {
    let screen: Bool
    let ssh: Bool
    var available: Bool { screen || ssh }

    static func check(_ address: String) async throws -> Self {
        let adapter = try await LAN.directInterface(for: address)
        async let screen = reachable(address, from: adapter.address, port: 5900)
        async let ssh = reachable(address, from: adapter.address, port: 22)
        return await Services(screen: screen, ssh: ssh)
    }

    private static func reachable(_ address: String, from source: String, port: NWEndpoint.Port) async -> Bool {
        guard let target = IPv4Address(address), let local = IPv4Address(source) else { return false }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(local), port: .any)
        parameters.prohibitedInterfaceTypes = [.cellular, .other, .loopback]
        let connection = NWConnection(host: .ipv4(target), port: port, using: parameters)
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

struct HomeportError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

enum Wake {
    static func send(_ profile: StationProfile) async throws {
        guard profile.problem == nil, let bytes = profile.macBytes else {
            throw HomeportError("Проверьте параметры пробуждения.")
        }
        let adapter = try await LAN.directInterface(for: profile.address)
        try Task.checkCancellation()
        let packet = [UInt8](repeating: 0xff, count: 6) + Array(repeating: bytes, count: 16).flatMap { $0 }
        var index = adapter.index
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw HomeportError("Не удалось открыть UDP-сокет.") }
        defer { close(fd) }
        var enabled: Int32 = 1
        let size = socklen_t(MemoryLayout<Int32>.size)
        guard index != 0, setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, size) == 0,
              setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &enabled, size) == 0 else {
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
}
