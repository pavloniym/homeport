import SwiftUI

struct StationView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var station = Station()
    @ObservedObject var lid: LidSession
    @ObservedObject var link: PeerLink
    @State private var advanced = false
    @State private var security = false
    @State private var confirmLid = false
    @State private var refreshID = UUID()

    var body: some View {
        VStack(spacing: 14) {
            Harbor(caption: "Этот Mac", title: "Домашняя станция",
                   detail: "\(station.account)   ·   \(station.address ?? "Нет локального адреса")")
            HStack {
                Button("Дополнительно") { advanced = true }
                    .popover(isPresented: $advanced) { networkOptions }
                Button("Защита") { security = true }
                    .popover(isPresented: $security) { securityOptions }
                Button("Запуск при входе") { Station.settings("LoginItems-Settings.extension?UserItems") }
                Spacer()
                Button { refreshID = UUID() } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
            }
            Panel {
                StationPairRow(link: link)
                Divider()
                ControlRow(icon: "macwindow", title: "Общий доступ к экрану",
                           detail: serviceHint(station.services?.screen, port: 5900), tint: .indigo) {
                    Button("Настроить") { Station.settings("Sharing-Settings.extension?Services_ScreenSharing") }
                }
                Divider()
                ControlRow(icon: "terminal", title: "Удалённый вход по SSH",
                           detail: serviceHint(station.services?.ssh, port: 22), tint: .teal) {
                    Button("Настроить") { Station.settings("Sharing-Settings.extension?Services_RemoteLogin") }
                }
                Divider()
                ControlRow(icon: "bolt.fill", title: "Питание и сон", detail: powerHint, tint: .orange) {
                    Button("Параметры") { Station.settings("Battery-Settings.extension?options") }
                }
                Divider()
                ControlRow(icon: "laptopcomputer", title: "Закрытая крышка без монитора",
                           detail: lidHint, tint: .purple) {
                    switch lid.phase {
                    case .idle:
                        Button("Включить…") { confirmLid = true }
                            .disabled(station.power?.pluggedIn != true || station.power?.sleepDisabled == true)
                    case .running: Button("Остановить") { lid.stop() }
                    case .authorizing, .stopping: ProgressView().controlSize(.small)
                    }
                }
            }
            if let message = lid.message {
                Hint(text: message, warning: true)
            } else if station.networkListeners?.isEmpty == false {
                Hint(text: "Службы macOS слушают сетевые интерфейсы. Прямые подключения обходят привязку Homeport. Откройте «Защита».", warning: true)
            } else {
                Hint(text: "Разрешите вход только своей учётной записи. Перед отъездом проверьте доступ с рабочего Mac через мобильную точку доступа.")
            }
        }
        .task(id: refreshID) { await station.refresh() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshID = UUID() }
        }
        .onChange(of: lid.phase) { phase in
            if phase == .idle || phase == .running { refreshID = UUID() }
        }
        .alert("Запретить системный сон?", isPresented: $confirmLid) {
            Button("Отмена", role: .cancel) {}
            Button("Включить режим") { lid.start() }
        } message: {
            Text("Экспериментальный режим меняет системный параметр pmset disablesleep с правами администратора. Оставьте Mac на зарядке с открытыми вентиляционными отверстиями. Не убирайте его в сумку.\n\nПри отключении питания или выходе из Homeport приложение попытается вернуть сон. После сбоя проверьте pmset -g. Команда восстановления в Терминале — sudo pmset -a disablesleep 0.")
        }
    }

    private func serviceHint(_ ready: Bool?, port: UInt16) -> String {
        guard let ready else { return "Проверяем локальный порт…" }
        if station.networkListeners?.contains(port) == true {
            return "Порт \(port) слушает сеть. Проверьте правила доступа."
        }
        return ready ? "Локальный порт доступен" : "Нет ответа. Включайте только нужные службы."
    }

    private var securityOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Доступ в обход Homeport").font(.headline)
            if let ports = station.networkListeners {
                Text(ports.isEmpty
                     ? "Сетевые слушатели TCP 22 и 5900 не обнаружены."
                     : "За пределами loopback обнаружены TCP-порты \(ports.sorted().map(String.init).joined(separator: ", ")).")
            } else {
                Text("Не удалось определить адреса системных служб.")
            }
            Text("Эта проверка не определяет доступность из интернета. Убедитесь, что на роутере нет проброса портов, а входящий доступ ограничен и для IPv6.")
            Text("В «Общем доступе» выберите «Только этим пользователям» и свой аккаунт. Не включайте отдельный VNC-пароль. Выключите службы, которые не используете.")
            Text("Остановка Homeport не отключает SSH и общий доступ к экрану в macOS. Брандмауэр может разрешать исключения для этих служб.")
            Button("Открыть настройки сети") { Station.settings("Network-Settings.extension") }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(width: 440)
    }

    private var networkOptions: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Подключение по IP и Wake-on-LAN").font(.headline)
            Text("Для привязки через интернет эти поля не нужны.").foregroundStyle(.secondary)
            if station.tunnels.count > 1 {
                Picker("Адрес VPN", selection: $station.selectedVPN) {
                    ForEach(station.tunnels) { Text($0.address).tag($0.id) }
                }
            }
            HStack {
                Text("Адаптер WoL").foregroundStyle(.secondary)
                if station.adapters.isEmpty {
                    Text("Не найден")
                } else {
                    Picker("Сетевой адаптер", selection: $station.selectedLAN) {
                        ForEach(station.adapters) { adapter in
                            Text("\(adapter.id)   \(adapter.mac)").tag(adapter.id)
                        }
                    }.labelsHidden().frame(width: 212)
                }
                Spacer()
                Button { station.copy() } label: {
                    Label(station.copied ? "Скопировано" : "Данные для IP",
                          systemImage: station.copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
                .disabled(station.address == nil)
            }
        }
        .padding(18)
        .frame(width: 520)
    }

    private var powerHint: String {
        guard let power = station.power else { return "Проверяем настройки…" }
        let source = power.pluggedIn ? "Сеть" : "Батарея"
        let idle = power.idleSleepOff || power.sleepDisabled ? "автосон выкл." : "автосон вкл."
        let wake = power.wakeOnNetwork ? "пробуждение вкл." : "пробуждение выкл."
        return power.pluggedIn ? "\(source)  ·  \(idle)  ·  \(wake)" : "Батарея. Подключите зарядное устройство."
    }

    private var lidHint: String {
        switch lid.phase {
        case .idle:
            if station.power?.sleepDisabled == true { return "Системный сон уже отключён. См. справку." }
            return station.power?.pluggedIn == true ? "Экспериментальный режим. Потребуются права администратора." : "Подключите адаптер питания."
        case .authorizing: return "Ожидаем разрешения администратора…"
        case .running: return "Сон отключён. Оставьте Homeport запущенным."
        case .stopping: return "Возвращаем системный сон…"
        }
    }
}
