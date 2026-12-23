import SwiftUI

@main
struct HomeportApp: App {
    @StateObject private var lid = LidSession()
    @StateObject private var link = PeerLink()

    var body: some Scene {
        WindowGroup(id: "main") {
            MainView(lid: lid, link: link)
                .onAppear { link.resume() }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                    link.protectSession()
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in
                    link.protectSession()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    link.protectSession()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
        MenuBarExtra("Homeport", systemImage: "laptopcomputer", isInserted: .constant(lid.phase != .idle || link.active)) {
            Text("Homeport")
            if link.active {
                Button(link.isStation ? "Приостановить доступ" : "Отключиться") { link.disconnect() }
            }
            if lid.phase == .running { Button("Вернуть системный сон") { lid.stop() } }
        }
    }
}

private struct MainView: View {
    @ObservedObject var lid: LidSession
    @ObservedObject var link: PeerLink
    @StateObject private var connection = Connection()
    @AppStorage("section") private var section = 0
    @State private var help = false

    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                HStack {
                    Text("Homeport").font(.system(size: 16, weight: .bold, design: .rounded))
                    Spacer()
                    Button { help.toggle() } label: {
                        Image(systemName: "questionmark.circle").font(.system(size: 17))
                    }
                    .buttonStyle(.plain)
                    .help("Настройка двух Mac")
                    .keyboardShortcut("?", modifiers: .command)
                }
                Picker("Режим работы", selection: $section) {
                    Text("Подключиться").tag(0)
                    Text("Этот Mac").tag(1)
                    Text("По IP").tag(2)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 315)
            }
            switch section {
            case 1: StationView(lid: lid, link: link)
            case 2: ConnectionView(connection: connection)
            default: PairingView(link: link)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 22)
        .frame(width: 656)
        .sheet(isPresented: $help) { Guide() }
    }
}

private struct Guide: View {
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Настройка двух Mac").font(.title2.bold())
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    topic("1. Подготовьте домашний Mac",
                          "В разделе «Этот Mac» включите общий доступ к экрану и удалённый вход через системные настройки. Выберите «Только этим пользователям» и добавьте собственную учётную запись в обе службы. Не включайте отдельный VNC-пароль.")
                    topic("2. Свяжите устройства",
                          "На станции нажмите «Создать приглашение» и выберите нужные службы. По умолчанию доступен только экран. На рабочем Mac вставьте его в разделе «Подключиться» и нажмите «Связать Mac». Сверьте коды на двух экранах, затем подтвердите привязку на домашнем Mac. Приглашение действует до 5 минут. Если запрошенный доступ или коды не совпадают, отмените привязку.")
                    topic("3. Проверьте подключение",
                          "Откройте разрешённую службу. Подтвердите действие на рабочем Mac через Touch ID или пароль. Для входа на станцию используйте её учётную запись. Приложение подключается через локальные порты 127.0.0.1. Проверьте обе службы через другую сеть. Оставьте Homeport запущенным на обоих Mac.")
                    topic("Как передаются данные",
                          "Сеть iroh помогает установить прямое соединение. Если сеть его блокирует, доступ идёт через публичный ретранслятор. Данные зашифрованы, оператор видит адреса, время и объём передачи. Кнопка с корзиной удаляет привязку на этом устройстве.")
                    topic("Защита системных служб",
                          "Привязка ограничивает только канал Homeport. Службы macOS могут принимать прямые подключения из других сетей. Ограничьте список пользователей, не включайте отдельный VNC-пароль и отключайте ненужные службы. Проверьте брандмауэр и роутер, включая IPv6. Не открывайте порты 22, 5900 и UDP 9 в интернет.")
                    topic("4. Оставьте станцию на питании",
                          "В настройках аккумулятора отключите автосон при питании от сети и включите пробуждение для доступа по сети. Оставьте пользователя в системе и заблокируйте экран. После перезагрузки может понадобиться локальный вход.")
                    topic("Работа с закрытой крышкой",
                          "Штатный вариант — питание, внешний монитор, клавиатура и мышь. Без монитора можно включить экспериментальный режим в разделе «Этот Mac». Не завершайте Homeport. После сбоя проверьте SleepDisabled командой pmset -g. Если Homeport оставил значение 1, верните сон командой sudo pmset -a disablesleep 0. Проверьте результат до отъезда.")
                    topic("Пробуждение из сна",
                          "Для пробуждения откройте «По IP». В локальной сети нужен MAC-адрес активного адаптера станции. Предпочтителен Ethernet с поддержкой WoL. Пробуждение по Wi-Fi зависит от оборудования. Из интернета нужен другой включённый доступный по SSH узел дома с командой wakeonlan. Проверьте его SSH-ключ и настройте вход по ключу без запроса пароля. Введите user@IP этого узла в поле «SSH-сервер».")
                }
                .textSelection(.enabled)
                .padding(.trailing, 10)
            }
        }
        .padding(24)
        .frame(width: 538, height: 525)
    }

    private func topic(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
