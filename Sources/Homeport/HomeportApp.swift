import SwiftUI

@main
struct HomeportApp: App {
    @StateObject private var lid = LidSession()

    var body: some Scene {
        WindowGroup(id: "main") {
            MainView(lid: lid)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
        MenuBarExtra("Homeport", systemImage: "laptopcomputer", isInserted: .constant(lid.phase != .idle)) {
            Text("Homeport")
            if lid.phase == .running { Button("Вернуть системный сон") { lid.stop() } }
        }
    }
}

struct MainView: View {
    @ObservedObject var lid: LidSession
    @StateObject private var connection = Connection()
    @AppStorage("lan.section") private var section = 0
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
                    .help("Как подключить два Mac")
                    .accessibilityLabel("Как подключить два Mac")
                    .keyboardShortcut("?", modifiers: .command)
                }
                Picker("Режим работы", selection: $section) {
                    Text("Подключиться").tag(0)
                    Text("Этот Mac").tag(1)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 248)
            }
            if section == 1 {
                StationView(lid: lid)
            } else {
                ConnectionView(connection: connection)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 8)
        .padding(.bottom, 22)
        .frame(width: 600)
        .sheet(isPresented: $help) { Guide() }
    }
}

private struct Guide: View {
    @Environment(\.dismiss) var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Как подключить два Mac").font(.title2.bold())
                Spacer()
                Button("Готово") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Divider()
            topic("1. Подключите оба Mac к домашней сети",
                  "Подойдёт Wi-Fi или Ethernet в одной подсети. Если macOS запросит доступ к локальной сети, разрешите его для Homeport.")
            topic("2. На домашнем Mac откройте «Этот Mac»",
                  "Включите «Общий доступ к экрану» для своей учётной записи. Для команд также включите «Удалённый вход». Не задавайте отдельный пароль VNC и не открывайте порты на роутере.")
            topic("3. На втором Mac выберите «Подключиться»",
                  "Выберите устройство и сверьте IP с домашним Mac. Если его нет в списке, скопируйте данные из «Этот Mac» и вставьте при добавлении. Вход подтверждается на этом Mac и в системном клиенте.")
            topic("Питание и пробуждение",
                  "Для пробуждения нужен MAC-адрес адаптера. Проверьте выход из сна для доступа по сети. Надёжнее использовать Ethernet. При закрытой крышке подключите питание и внешний монитор.")
            topic("Кто может подключиться",
                  "Доступом управляет macOS. Закрытие Homeport не отключает общий экран и SSH. Если Mac больше не нужен, выключите службы в системных настройках.")
        }
        .padding(24)
        .frame(width: 478)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func topic(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.headline)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
