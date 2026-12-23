import Foundation

struct StationProfile: Codable, Equatable, Identifiable {
    var id: String { address }
    var address = ""
    var user = NSUserName()
    var mac = ""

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
        guard LAN.privateAddress(address) != nil else {
            return "Нужен локальный IPv4, например 192.168.1.42."
        }
        if user.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}\z"#, options: .regularExpression) == nil {
            return "Введите короткое имя пользователя Mac, например alex."
        }
        if !mac.isEmpty && macBytes == nil {
            return "Проверьте MAC-адрес. Пример — 00:11:22:33:44:55."
        }
        return nil
    }

    mutating func normalize() {
        address = address.trimmed
        user = user.trimmed
        mac = mac.trimmed.replacingOccurrences(of: "-", with: ":").uppercased()
    }

    static func parse(_ line: String) -> Self? {
        guard line.utf8.count <= 150 else { return nil }
        let fields = line.split(whereSeparator: \.isWhitespace)
        guard (1...2).contains(fields.count) else { return nil }
        let parts = fields[0].components(separatedBy: "@")
        guard parts.count <= 2, let ip = parts.last else { return nil }
        var result = Self(address: ip)
        if parts.count == 2 { result.user = parts[0] }
        if fields.count == 2 { result.mac = String(fields[1]) }
        result.normalize()
        return result.problem == nil ? result : nil
    }

    private static let key = "homeport.lan.station"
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
