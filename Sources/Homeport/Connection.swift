import AppKit
import SwiftUI

enum Service {
    case screen, ssh

    var bit: Int { self == .screen ? 1 : 2 }
    var title: String { self == .screen ? "Рабочий стол" : "Терминал SSH" }
    var symbol: String { self == .screen ? "macwindow" : "terminal" }

    func open(_ profile: StationProfile) async throws {
        guard profile.problem == nil else { throw HomeportError("Проверьте параметры станции.") }
        try await Owner.verify("Открыть доступ к устройству по адресу \(profile.address)")
        try await open(host: profile.address, user: profile.user)
    }

    func open(host: String, user: String, port: Int? = nil) async throws {
        let bundle = self == .screen ? "com.apple.ScreenSharing" : "com.apple.Terminal"
        var components = URLComponents()
        components.scheme = self == .screen ? "vnc" : "ssh"
        components.host = host
        components.port = port
        if self == .ssh { components.user = user }
        guard let url = components.url,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else {
            throw HomeportError("Проверьте адрес и наличие системного приложения.")
        }
        try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())
    }
}

@MainActor
final class Connection: ObservableObject {
    @Published private(set) var profile = StationProfile.load()
    @Published private(set) var services: Services?
    @Published private(set) var activity: String?
    @Published var notice: String?
    private var operation: Task<Void, Never>?

    var busy: Bool { activity != nil }

    var status: String {
        if let activity { return activity }
        guard let services else { return "Нет данных о подключении" }
        if services.screen && services.ssh { return "Станция на связи" }
        if services.screen { return "Доступен только экран" }
        if services.ssh { return "Доступен только SSH" }
        return "Нет ответа от станции"
    }

    func save(_ newProfile: StationProfile) {
        cancel()
        newProfile.save()
        profile = newProfile
        services = nil
        check()
    }

    func forget() {
        cancel()
        StationProfile.remove()
        profile = nil
        services = nil
    }

    func cancel() {
        operation?.cancel()
        activity = nil
        notice = nil
    }

    func check(wake: Bool = false) {
        guard let profile, !busy else { return }
        notice = nil
        activity = wake ? "Отправляем пакет…" : "Проверяем доступ…"
        operation = Task {
            defer { if !Task.isCancelled { activity = nil } }
            do {
                if wake {
                    if profile.wake == .relay { try await Owner.verify("Отправить команду пробуждения через SSH") }
                    try await Wake.send(profile)
                    try Task.checkCancellation()
                    activity = "Пакет отправлен. Ждём ответа…"
                }
                let clock = ContinuousClock()
                let deadline = clock.now + .seconds(45)
                repeat {
                    let result = await Services.check(profile.address)
                    try Task.checkCancellation()
                    services = result
                    if !wake || (result.screen && result.ssh) { break }
                    if result.available {
                        // Allow the other service to start without waiting the full timeout.
                        try await Task.sleep(for: .seconds(2))
                        let updated = await Services.check(profile.address)
                        try Task.checkCancellation()
                        services = updated
                        break
                    }
                    try await Task.sleep(for: .seconds(2))
                } while clock.now < deadline
                if services?.available == false {
                    notice = wake
                        ? "Станция не ответила после отправки пакета. Проверьте питание, сетевой адаптер и настройки пробуждения."
                        : "Проверьте адрес, сеть, общий доступ и режим сна домашнего Mac."
                }
            } catch {
                if !Task.isCancelled { notice = error.localizedDescription }
            }
        }
    }

    func open(_ service: Service) {
        guard let profile else { return }
        notice = nil
        Task {
            do { try await service.open(profile) }
            catch { notice = error.localizedDescription }
        }
    }
}
