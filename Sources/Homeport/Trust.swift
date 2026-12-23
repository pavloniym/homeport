import CryptoKit
import Foundation
import LocalAuthentication
import Security

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

struct PairedMac: Codable, Equatable {
    let hosting: Bool
    let peer: String
    let account: String
    let permissions: Int

    static func validID(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    var valid: Bool {
        Self.validID(peer) && StationProfile.validUser(account) && (1...3).contains(permissions)
    }

    var access: String {
        switch permissions {
        case 1: return "Только экран"
        case 2: return "Только SSH"
        default: return "Экран и SSH"
        }
    }

    func permits(_ service: Service) -> Bool { permissions & service.bit != 0 }
}

// The private identity, authorized peer and resume policy are one Keychain
// item. Never reconstruct any part of the grant from UserDefaults.
struct TrustRecord: Codable {
    let pair: PairedMac
    let secret: Data
    var enabled: Bool

    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "dev.pavloniym.Homeport",
        kSecAttrAccount as String: "pair-v2",
        kSecAttrSynchronizable as String: false
    ]

    static func load() throws -> Self? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let result = try? JSONDecoder().decode(Self.self, from: data),
              result.secret.count == 32, result.pair.valid else {
            throw HomeportError("Нет доступа к привязке в Связке ключей. Разблокируйте её и перезапустите Homeport.")
        }
        return result
    }

    func insert() throws {
        guard pair.valid, secret.count == 32 else { throw HomeportError("Недопустимая привязка.") }
        var record = Self.query
        record[kSecValueData as String] = try JSONEncoder().encode(self)
        record[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(record as CFDictionary, nil) == errSecSuccess else {
            throw HomeportError("Привязку не удалось записать в Связку ключей. Доступ не предоставлен.")
        }
    }

    static func require(_ pair: PairedMac) throws -> Self {
        guard let record = try load(), record.pair == pair else {
            throw HomeportError("Данные привязки изменились. Подключение остановлено.")
        }
        return record
    }

    mutating func setEnabled(_ value: Bool) throws {
        guard enabled != value else { return }
        enabled = value
        let update = [kSecValueData as String: try JSONEncoder().encode(self)]
        guard SecItemUpdate(Self.query as CFDictionary, update as CFDictionary) == errSecSuccess else {
            throw HomeportError("Не удалось сохранить статус в Связке ключей. Проверьте его перед перезапуском.")
        }
    }

    static func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw HomeportError("Соединение остановлено, но привязка не удалена. Проверьте доступ к Связке ключей.")
        }
    }
}

@MainActor
enum Owner {
    static func verify(_ reason: String, context: LAContext = LAContext()) async throws {
        context.touchIDAuthenticationAllowableReuseDuration = 0
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else {
            throw HomeportError("Не удалось подтвердить личность.")
        }
        try Task.checkCancellation()
    }
}

enum LinkBinary {
    static func verifiedURL() throws -> URL {
        let app = Bundle.main
        let url = app.bundleURL.appendingPathComponent("Contents/Helpers/homeport-link")
        guard let expected = app.object(forInfoDictionaryKey: "HomeportLinkSHA256") as? String,
              let binary = try? Data(contentsOf: url, options: .mappedIfSafe),
              Data(SHA256.hash(data: binary)).hex == expected else {
            throw HomeportError("Сетевой модуль отсутствует или изменён. Установите целую сборку Homeport.")
        }
        return url
    }
}
