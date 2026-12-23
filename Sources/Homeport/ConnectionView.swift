import SwiftUI

struct ConnectionView: View {
    @ObservedObject var connection: Connection
    @State private var draft: StationProfile?
    @State private var confirmingRemoval = false

    var body: some View {
        VStack(spacing: 16) {
            if let profile = connection.profile {
                controls(profile)
            } else {
                NearbyView { edit($0) }
            }
        }
        .onAppear { connection.check() }
        .onDisappear { connection.cancel() }
        .sheet(item: $draft, onDismiss: {
            if connection.services == nil && connection.notice == nil { connection.check() }
        }) { profile in
            ProfileEditor(connection: connection, draft: profile)
        }
        .alert("Забыть этот Mac?", isPresented: $confirmingRemoval) {
            Button("Отмена", role: .cancel) {}
            Button("Забыть", role: .destructive) { connection.forget() }
        } message: {
            Text("Homeport удалит сохранённый адрес с этого компьютера. Системные службы и открытые сеансы останутся активны.")
        }
    }

    private func edit(_ profile: StationProfile) {
        connection.cancel()
        draft = profile
    }

    @ViewBuilder
    private func controls(_ profile: StationProfile) -> some View {
        Harbor(caption: "Локальная сеть", title: profile.address,
               detail: connection.status, online: connection.busy ? nil : connection.services?.available)
        HStack {
            Label(profile.user, systemImage: "person.crop.circle").lineLimit(1).truncationMode(.middle)
            Spacer()
            if connection.busy {
                ProgressView().controlSize(.small)
                Button("Отменить") { connection.cancel() }
            } else {
                Button { connection.check() } label: { Label("Проверить", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
            }
            Button("Изменить") { edit(profile) }
            Button { confirmingRemoval = true } label: { Image(systemName: "trash") }
                .help("Забыть этот Mac")
                .accessibilityLabel("Забыть этот Mac")
        }
        Panel {
            service(.screen, available: connection.services?.screen)
            Divider()
            service(.ssh, available: connection.services?.ssh)
            Divider()
            ControlRow(icon: "power", title: "Пробуждение",
                       detail: profile.mac.isEmpty ? "Требуется MAC-адрес" : "Wake-on-LAN", tint: .orange) {
                if profile.mac.isEmpty {
                    Button("Настроить") { edit(profile) }
                } else {
                    Button("Разбудить") { connection.check(wake: true) }.disabled(connection.busy)
                }
            }
        }
        if let notice = connection.notice {
            Hint(text: notice, warning: true)
        } else {
            Hint(text: "Для входа используйте учётную запись домашнего Mac.")
        }
    }

    private func service(_ service: Service, available: Bool?) -> some View {
        ControlRow(icon: service.symbol, title: service.title,
                   detail: available.map { $0 ? "Доступен" : "Нет ответа" } ?? "Нет данных",
                   tint: service == .screen ? .blue : .teal) {
            if service == .screen {
                Button("Открыть экран") { connection.open(service) }.buttonStyle(.borderedProminent).tint(.blue)
            } else {
                Button("Открыть SSH") { connection.open(service) }
            }
        }
        .disabled(connection.busy || available != true)
    }
}

private struct NearbyView: View {
    let select: (StationProfile) -> Void
    @StateObject private var discovery = Discovery()
    @State private var pasteFailed = false

    var body: some View {
        VStack(spacing: 16) {
            Harbor(caption: "Локальная сеть", title: "Выберите Mac",
                   detail: "Подключите оба Mac к одной сети.")
            HStack {
                Text("Устройства рядом").font(.headline)
                Spacer()
                Button { discovery.start() } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r", modifiers: .command)
            }
            Panel {
                if discovery.devices.isEmpty {
                    ControlRow(icon: "wifi", title: discovery.message == nil ? "Поиск устройств…" : "Нет подключения",
                               detail: discovery.message ?? "На другом Mac включите общий доступ к экрану или удалённый вход.") {
                        EmptyView()
                    }
                    .frame(minHeight: 94)
                } else {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(discovery.devices) { device in
                                if device.id != discovery.devices.first?.id { Divider() }
                                ControlRow(icon: "desktopcomputer", title: device.name, detail: device.address) {
                                    Button("Выбрать") { select(StationProfile(address: device.address)) }
                                }
                            }
                        }
                    }
                    .frame(height: min(204, CGFloat(discovery.devices.count) * 70))
                }
            }
            HStack {
                Text("Нет в списке?").foregroundStyle(.secondary)
                Spacer()
                Button("Ввести IP вручную") { select(StationProfile()) }
                Button("Вставить данные") {
                    if let profile = NSPasteboard.general.string(forType: .string).flatMap(StationProfile.parse) {
                        pasteFailed = false
                        select(profile)
                    } else {
                        pasteFailed = true
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            Hint(text: pasteFailed ? "В буфере нет адреса Mac. Скопируйте данные или введите IP вручную."
                                   : "Скопируйте данные на домашнем Mac во вкладке «Этот Mac».", warning: pasteFailed)
        }
        .onAppear { discovery.start() }
        .onDisappear { discovery.stop() }
    }
}

private struct ProfileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var connection: Connection
    @State var draft: StationProfile
    @State private var error: String?
    @State private var checking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text(connection.profile == nil ? "Добавить Mac" : "Настройки Mac").font(.title2.bold())
                Spacer()
                Button("Вставить данные") {
                    guard let text = NSPasteboard.general.string(forType: .string),
                          let profile = StationProfile.parse(text) else {
                        error = "Скопируйте данные с другого Mac или введите их вручную."
                        return
                    }
                    draft = profile
                    error = nil
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("IP-адрес")
                    TextField("192.168.1.42", text: $draft.address)
                }
                GridRow {
                    Text("Пользователь SSH")
                    TextField("alex", text: $draft.user)
                }
                GridRow {
                    Text("MAC-адрес")
                    TextField("Для пробуждения, необязательно", text: $draft.mac)
                }
            }
            .textFieldStyle(.roundedBorder)
            Hint(text: error ?? "Сверьте IP во вкладке «Этот Mac» на домашнем компьютере. Пароль здесь не нужен.", warning: error != nil)
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Сохранить") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .disabled(checking)
        .padding(24)
        .frame(width: 452)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        draft.normalize()
        if let problem = draft.problem { error = problem; return }
        checking = true
        Task {
            defer { checking = false }
            do {
                _ = try await LAN.directInterface(for: draft.address)
                connection.save(draft)
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
