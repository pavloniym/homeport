import AppKit
import CryptoKit
import LocalAuthentication
import Security
import SwiftUI

@MainActor
final class PeerLink: ObservableObject {
    enum Phase { case idle, starting, inviting, confirming, waiting, serving, connecting, online, failed }

    @Published private(set) var pair: PairedMac?
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var invitation = ""
    @Published private(set) var fingerprint = ""
    @Published private(set) var route = "Защищённое соединение"
    @Published private(set) var services: Services?
    @Published private(set) var hosting = false
    @Published private(set) var authenticating = false
    @Published private(set) var opening: Service?
    @Published var error: String?

    private var helper: Process?
    private var retry: Task<Void, Never>?
    private var pipe: FileHandle?
    private var authentication: LAContext?
    private var newKey: Data?
    private var token = ""
    private var expected = ""
    private var user = ""
    private var candidate = ""
    private var permissions = 0
    private var launched = false
    private var clipboardVersion: Int?

    var active: Bool { helper != nil || retry != nil }
    var isStation: Bool { pair?.hosting ?? hosting }

    func resume() {
        guard !launched else { return }
        launched = true
        do {
            if let record = try TrustRecord.load() {
                pair = record.pair
                if record.enabled { start(record) }
            } else if UserDefaults.standard.data(forKey: "homeport.paired.v1") != nil {
                error = "Старая привязка отключена. Обновите оба Mac и создайте новую пару."
            }
        } catch { failure(error.localizedDescription) }
    }

    func invite(permissions: Int) {
        guard pair == nil, !active, (1...3).contains(permissions) else { return }
        var secret = Data(count: 32)
        guard secret.withUnsafeMutableBytes({ SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }) == errSecSuccess else {
            error = "Не удалось создать приглашение."
            return
        }
        begin(host: true, token: secret.hex, account: NSUserName(), permissions: permissions)
    }

    func join(_ code: String) {
        guard pair == nil, !active else { return }
        let fields = code.trimmed.components(separatedBy: ":")
        guard fields.count == 4, fields[0] == "hp2", PairedMac.validID(fields[1]),
              PairedMac.validID(fields[2]), StationProfile.validUser(fields[3]) else {
            error = "Нужно полное приглашение из Homeport 1.2 на домашнем Mac."
            return
        }
        begin(host: false, peer: fields[1], token: fields[2], account: fields[3], permissions: 0)
    }

    private func begin(host: Bool, peer: String = "", token: String, account: String, permissions: Int) {
        stop()
        do {
            guard StationProfile.validUser(account), try TrustRecord.load() == nil else {
                throw HomeportError("Проверьте имя пользователя и отсутствие действующей привязки.")
            }
            hosting = host
            user = account
            expected = peer
            self.token = token
            self.permissions = permissions
            // Each invitation gets a fresh identity, including after revocation.
            let key = Curve25519.Signing.PrivateKey().rawRepresentation
            newKey = key
            try launch(host ? "invite \(key.hex) \(token) \(permissions)" : "pair \(key.hex) \(peer) \(token)")
        } catch { failure(error.localizedDescription) }
    }

    private func start(_ record: TrustRecord) {
        guard record.enabled, record.pair == pair else { return }
        stop()
        hosting = record.pair.hosting
        permissions = record.pair.permissions
        let config = "\(record.secret.hex) \(record.pair.peer)"
        do { try launch(hosting ? "host \(config) \(permissions)" : "client \(config)") }
        catch { failure(error.localizedDescription) }
    }

    func connect() {
        guard let pair, !active else { return }
        authorize("Возобновить связь с привязанным Mac") {
            guard self.pair == pair, !self.active else { return }
            var record = try TrustRecord.require(pair)
            try record.setEnabled(true)
            self.start(record)
        }
    }

    func copyInvitation() {
        guard phase == .inviting else { return }
        let board = NSPasteboard.general
        board.clearContents()
        if board.setString(invitation, forType: .string) {
            board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
            clipboardVersion = board.changeCount
        }
    }

    func approve() {
        guard phase == .confirming, let child = helper, pair == nil else { return }
        let grant = PairedMac(hosting: true, peer: candidate, account: user, permissions: permissions)
        authorize("Предоставить доступ к этому Mac. \(grant.access)") {
            guard self.helper === child, child.isRunning, self.phase == .confirming else { return }
            try self.persist(grant)
            self.write("approve \(grant.peer)")
        }
    }

    private func persist(_ grant: PairedMac) throws {
        guard let newKey else { throw HomeportError("Срок привязки истёк.") }
        try TrustRecord(pair: grant, secret: newKey, enabled: true).insert()
        pair = grant
        self.newKey = nil
        UserDefaults.standard.removeObject(forKey: "homeport.paired.v1")
        UserDefaults.standard.removeObject(forKey: "homeport.reconnect")
    }

    func refresh() {
        guard phase == .online else { return }
        services = nil
        write("check")
    }

    func disconnect() {
        stop()
        guard let pair else { return }
        do {
            var record = try TrustRecord.require(pair)
            try record.setEnabled(false)
        } catch { failure(error.localizedDescription) }
    }

    func forget() {
        disconnect()
        do {
            try TrustRecord.remove()
            pair = nil
            error = nil
        } catch { failure(error.localizedDescription) }
    }

    func protectSession() {
        // A locked home station must keep serving its pre-approved client.
        if pair?.hosting != true { stop() }
    }

    private func authorize(_ reason: String, action: @escaping @MainActor () throws -> Void) {
        guard authentication == nil else { return }
        let context = LAContext()
        authentication = context
        authenticating = true
        error = nil
        Task {
            do {
                try await Owner.verify(reason, context: context)
            } catch {
                guard authentication === context else { return }
                authentication = nil
                authenticating = false
                self.error = "Не удалось подтвердить действие. Доступ не предоставлен."
                return
            }
            guard authentication === context else { return }
            authentication = nil
            authenticating = false
            do { try action() }
            catch { failure(error.localizedDescription) }
        }
    }

    func open(_ service: Service) {
        guard phase == .online, let pair, !pair.hosting, pair.permits(service),
              opening == nil, let child = helper else { return }
        authorize("Открыть сеанс «\(service.title)» на домашнем Mac") {
            guard self.helper === child, child.isRunning, self.phase == .online else { return }
            self.opening = service
            self.write("open \(service.bit)")
        }
    }

    private func handoff(_ service: Service, port: UInt16) {
        guard let pair, pair.permits(service), let child = helper, opening == service else { return }
        Task {
            guard self.helper === child, child.isRunning, self.opening == service else { return }
            do { try await service.open(host: "127.0.0.1", user: pair.account, port: Int(port)) }
            catch {
                if self.helper === child {
                    self.stop()
                    self.error = "Системное приложение не открылось. Соединение остановлено."
                }
            }
        }
    }

    private func launch(_ configuration: String) throws {
        phase = .starting
        let child = Process()
        let input = Pipe()
        let output = Pipe()
        child.executableURL = try LinkBinary.verifiedURL()
        child.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
        child.standardInput = input
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        try child.run()
        helper = child
        pipe = input.fileHandleForWriting
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        write(configuration)
        Task {
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    guard helper === child else { return }
                    receive(line)
                }
            } catch {}
            if helper === child { fail() }
        }
    }

    private func write(_ message: String) {
        do { try pipe?.write(contentsOf: Data((message + "\n").utf8)) }
        catch { fail() }
    }

    private func receive(_ line: String) {
        let fields = line.components(separatedBy: " ")
        let value = fields.count > 1 ? fields[1] : ""
        switch fields[0] {
        case "ready" where phase == .starting && PairedMac.validID(value):
            if hosting && pair == nil {
                invitation = "hp2:\(value):\(token):\(user)"
                phase = .inviting
            } else {
                phase = hosting ? .serving : .connecting
            }
            token = ""
        case "confirm" where phase == .inviting && fields.count == 3 && PairedMac.validID(value):
            clearInvitation()
            candidate = value
            showCode(fields[2], phase: .confirming)
        case "waiting" where phase == .connecting && !hosting && pair == nil:
            showCode(value, phase: .waiting)
        case "trusted" where fields.count == 3 && PairedMac.validID(value):
            guard let mask = Int(fields[2]), (1...3).contains(mask) else { fail(); return }
            if hosting {
                guard phase == .confirming, pair?.peer == value, pair?.permissions == mask else { fail(); return }
            } else {
                guard phase == .waiting, value == expected else { fail(); return }
                do { try persist(PairedMac(hosting: false, peer: value, account: user, permissions: mask)) }
                catch { failure(error.localizedDescription); return }
            }
            clearInvitation()
            phase = hosting ? .serving : .connecting
        case "online" where phase == .connecting && pair?.hosting == false:
            phase = .online
            updateServices(value)
        case "services" where phase == .online: updateServices(value)
        case "port" where phase == .online && fields.count == 3:
            guard let opening, String(opening.bit) == value, let port = UInt16(fields[2]), port > 1023 else {
                fail()
                return
            }
            handoff(opening, port: port)
        case "accepted", "ended", "denied":
            if let opening, String(opening.bit) == value {
                self.opening = nil
                if fields[0] == "ended" { error = "Локальный порт недоступен или истекло время подключения." }
                if fields[0] == "denied" { error = "Станция запретила доступ к этой службе." }
            }
        case "unavailable":
            opening = nil
            error = "Закройте один из открытых сеансов."
        case "direct": route = "Прямое соединение"
        case "relayed": route = "Через ретранслятор"
        case "switching": route = "Смена маршрута…"
        case "limited": failure("Лимит попыток исчерпан. Создайте новое приглашение.")
        default: fail()
        }
    }

    private func showCode(_ value: String, phase: Phase) {
        guard value.count == 16 && value.allSatisfy(\.isHexDigit) else { fail(); return }
        fingerprint = value.uppercased()
        self.phase = phase
    }

    private func updateServices(_ value: String) {
        guard let mask = Int(value), (0...3).contains(mask) else { fail(); return }
        services = Services(screen: mask & 1 != 0, ssh: mask & 2 != 0)
    }

    private func clearInvitation() {
        if let clipboardVersion, NSPasteboard.general.changeCount == clipboardVersion {
            NSPasteboard.general.clearContents()
        }
        clipboardVersion = nil
        token = ""
        invitation = ""
        fingerprint = ""
        candidate = ""
    }

    private func failure(_ message: String) {
        stop()
        phase = .failed
        error = message
    }

    private func fail() {
        failure(pair == nil
            ? "Связать Mac не удалось. Проверьте интернет и создайте новое приглашение."
            : "Соединение прервано. Проверьте интернет и доступность Homeport на станции.")
        guard let pair, pair.hosting else { return }
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard !Task.isCancelled, let self else { return }
            self.retry = nil
            do { self.start(try TrustRecord.require(pair)) }
            catch { self.failure(error.localizedDescription) }
        }
    }

    private func stop() {
        retry?.cancel()
        retry = nil
        authentication?.invalidate()
        authentication = nil
        authenticating = false
        opening = nil
        let previous = helper
        helper = nil
        if let previous, previous.isRunning { previous.terminate() }
        try? pipe?.close()
        pipe = nil
        clearInvitation()
        newKey = nil
        services = nil
        error = nil
        hosting = false
        route = "Защищённое соединение"
        phase = .idle
    }
}
