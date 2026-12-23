import SwiftUI

struct StationView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var station = Station()
    @ObservedObject var lid: LidSession
    @State private var powerOptions = false
    @State private var confirmLid = false
    @State private var refreshID = UUID()

    var body: some View {
        VStack(spacing: 16) {
            Harbor(caption: "Адрес этого Mac", title: station.address ?? "Нет подключения",
                   detail: station.address == nil ? "Проверьте Wi-Fi или Ethernet" : station.account,
                   online: station.address != nil)
            HStack {
                if station.interfaces.count > 1 {
                    Picker("Сеть", selection: $station.selectedLAN) {
                        ForEach(station.interfaces) { adapter in
                            Text("\(adapter.id) · \(adapter.address)").tag(adapter.id)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 176)
                } else if let mac = station.lan?.mac, !mac.isEmpty {
                    Text("MAC  \(mac)").font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
                Button { refreshID = UUID() } label: { Image(systemName: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
                    .help("Обновить")
                    .accessibilityLabel("Обновить")
                Button { station.copy() } label: {
                    Label(station.copied ? "Скопировано" : "Скопировать данные",
                          systemImage: station.copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .disabled(station.address == nil)
                .help("Скопировать пользователя, локальный IP и MAC-адрес для второго Mac")
            }
            Panel {
                ControlRow(icon: "macwindow", title: "Общий доступ к экрану",
                           detail: serviceHint(port: 5900)) {
                    Button("Настроить") { Station.settings("Sharing-Settings.extension?Services_ScreenSharing") }
                }
                Divider()
                ControlRow(icon: "terminal", title: "Удалённый вход по SSH",
                           detail: serviceHint(port: 22), tint: .teal) {
                    Button("Настроить") { Station.settings("Sharing-Settings.extension?Services_RemoteLogin") }
                }
                Divider()
                ControlRow(icon: "bolt.fill", title: "Питание и сон", detail: powerHint, tint: .orange) {
                    Button("Параметры") { powerOptions = true }
                        .popover(isPresented: $powerOptions) { powerPanel }
                }
            }
            if let message = lid.message {
                Hint(text: message, warning: true)
            } else {
                Hint(text: "Разрешите доступ только своей учётной записи в настройках macOS. Службы останутся включены после выхода из Homeport.")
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
            Button("Включить") { lid.start() }
        } message: {
            Text("Экспериментальный режим меняет pmset disablesleep с правами администратора. Оставьте Mac на зарядке с открытой вентиляцией. Не убирайте его в сумку.\n\nПри отключении питания или выходе из Homeport приложение попытается вернуть сон. После сбоя проверьте pmset -g. Команда восстановления — sudo pmset -a disablesleep 0.")
        }
    }

    private func serviceHint(port: UInt16) -> String {
        guard let ports = station.networkListeners else { return "Проверьте в настройках macOS" }
        return ports.contains(port) ? "Принимает подключения" : "Служба не обнаружена"
    }

    private var powerHint: String {
        if lid.phase != .idle { return lidHint }
        guard let power = station.power else { return "Проверяем настройки…" }
        if !power.pluggedIn { return "Подключите зарядное устройство" }
        let idle = power.idleSleepOff || power.sleepDisabled ? "Автосон выкл." : "Автосон вкл."
        return idle + (power.wakeOnNetwork ? " · Пробуждение вкл." : " · Пробуждение выкл.")
    }

    private var powerPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Выход из сна для доступа по сети").font(.headline)
            Text("Включите эту опцию на домашнем Mac. Поддержка пробуждения зависит от адаптера и подключения к питанию.")
            Button("Открыть настройки питания") { Station.settings("Battery-Settings.extension?options") }
            Divider()
            Text("Закрытая крышка без монитора").font(.headline)
            Text(lidHint).foregroundStyle(.secondary)
            switch lid.phase {
            case .idle:
                Button("Включить…") {
                    powerOptions = false
                    confirmLid = true
                }
                .disabled(station.power?.pluggedIn != true || station.power?.sleepDisabled == true)
            case .running: Button("Вернуть системный сон") { lid.stop() }
            case .authorizing, .stopping: ProgressView().controlSize(.small)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(18)
        .frame(width: 360)
    }

    private var lidHint: String {
        switch lid.phase {
        case .idle:
            if station.power?.sleepDisabled == true { return "Системный сон уже отключён. Проверьте pmset -g." }
            return station.power?.pluggedIn == true ? "Экспериментальный режим. Потребуются права администратора." : "Подключите адаптер питания."
        case .authorizing: return "Ожидаем разрешения администратора…"
        case .running: return "Сон отключён. Оставьте Homeport запущенным."
        case .stopping: return "Возвращаем системный сон…"
        }
    }
}
