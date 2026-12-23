import Foundation
import Network

enum WakeMethod: String, Codable, CaseIterable {
    case none = "Выкл."
    case lan = "В локальной сети"
    case relay = "Через SSH-сервер"
}

struct StationProfile: Codable, Equatable {
    var address = ""
    var user = ""
    var mac = ""
    var wake: WakeMethod = .none
    var relay = ""

    var destination: String { "\(user)@\(address)" }

    var usesTailnet: Bool { Self.isTailnet(address) }

    private static func ipv4(_ host: String) -> IPv4Address? {
        guard host.utf8.count <= 15, host.utf8.allSatisfy({ (48...57).contains($0) || $0 == 46 }) else {
            return nil
        }
        return IPv4Address(host)
    }

    static func isTailnet(_ host: String) -> Bool {
        if let ip = ipv4(host) {
            let bytes = ip.rawValue
            return bytes[0] == 100 && (64...127).contains(bytes[1])
        }
        return host.hasSuffix(".ts.net") && validName(host)
    }

    private static func validName(_ value: String) -> Bool {
        guard value.utf8.count <= 253 else { return false }
        return value.components(separatedBy: ".").allSatisfy {
            $0.range(of: #"^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\z"#, options: .regularExpression) != nil
        }
    }

    static func validHost(_ host: String) -> Bool {
        if isTailnet(host) { return true }
        guard let ip = ipv4(host) else {
            return host.hasSuffix(".local") && validName(host)
        }
        let bytes = ip.rawValue
        return bytes[0] == 10 ||
            (bytes[0] == 192 && bytes[1] == 168) ||
            (bytes[0] == 172 && (16...31).contains(bytes[1]))
    }

    static func validUser(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}\z"#, options: .regularExpression) != nil
    }

    var macBytes: [UInt8]? {
        let parts = mac.components(separatedBy: ":")
        guard parts.count == 6, parts.allSatisfy({ $0.utf8.count == 2 && $0.allSatisfy(\.isHexDigit) }) else {
            return nil
        }
        let bytes = parts.compactMap { UInt8($0, radix: 16) }
        guard bytes.count == 6, bytes[0] & 1 == 0, bytes.contains(where: { $0 != 0 }) else { return nil }
        return bytes
    }

    var problem: String? {
        guard Self.validHost(address) else {
            return "Укажите IPv4 из Tailscale или домашней сети, имя .ts.net или .local."
        }
        guard Self.validUser(user) else {
            return "Введите короткое имя учётной записи домашнего Mac, например alex."
        }
        guard wake != .none else { return nil }
        guard macBytes != nil else { return "Проверьте MAC-адрес. Пример — 00:11:22:33:44:55." }
        if wake == .relay {
            let parts = relay.components(separatedBy: "@")
            guard parts.count == 2, Self.validUser(parts[0]), Self.validName(parts[1]), parts[1] != address else {
                return "Укажите отдельный SSH-узел в формате user@имя-хоста или user@адрес."
            }
        }
        return nil
    }

    mutating func normalize() {
        address = address.trimmed.lowercased()
        user = user.trimmed
        mac = mac.trimmed.replacingOccurrences(of: "-", with: ":").uppercased()
        relay = relay.trimmed
    }

    init() {}

    init?(invitation: String) {
        let fields = invitation.split(whereSeparator: \.isWhitespace)
        guard (1...2).contains(fields.count) else { return nil }
        let parts = fields[0].components(separatedBy: "@")
        guard parts.count == 2 else { return nil }
        user = parts[0]
        address = parts[1]
        if fields.count == 2 { mac = String(fields[1]) }
        normalize()
        guard problem == nil, mac.isEmpty || macBytes != nil else { return nil }
    }

    private static let key = "homeport.station"
    static func load() -> Self? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let profile = try? JSONDecoder().decode(Self.self, from: data),
              profile.problem == nil else { return nil }
        return profile
    }

    func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: Self.key)
    }

    static func remove() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
