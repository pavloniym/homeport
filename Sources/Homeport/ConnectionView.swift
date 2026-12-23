import SwiftUI

struct ConnectionView: View {
    @ObservedObject var connection: Connection
    @State private var editing = false

    var body: some View {
        VStack(spacing: 16) {
            if let profile = connection.profile, !editing {
                Harbor(caption: profile.usesTailnet ? "Tailscale" : "Локальная сеть",
                       title: profile.address, detail: connection.status, online: connection.services?.available)
                HStack {
                    Label(profile.user, systemImage: "person.crop.circle")
                    Spacer()
                    if connection.busy {
                        ProgressView().controlSize(.small)
                        Button("Отменить") { connection.cancel() }
                    } else {
                        Button { connection.check() } label: { Label("Проверить", systemImage: "arrow.clockwise") }
                    }
                    Button {
                        connection.cancel()
                        editing = true
                    } label: {
                        Label("Изменить", systemImage: "slider.horizontal.3")
                    }
                }
                Panel {
                    service(.screen, available: connection.services?.screen)
                    Divider()
                    service(.ssh, available: connection.services?.ssh)
                    Divider()
                    ControlRow(icon: "power", title: "Пробуждение", detail: wakeDetail(profile), tint: .orange) {
                        if profile.wake == .none {
                            Button("Настроить") {
                                connection.cancel()
                                editing = true
                            }
                        } else {
                            Button("Разбудить") { connection.check(wake: true) }.disabled(connection.busy)
                        }
                    }
                }
                if let notice = connection.notice {
                    Hint(text: notice, warning: true)
                } else {
                    Hint(text: profile.usesTailnet
                         ? "Для входа используйте учётную запись домашнего Mac. Пароль запросит macOS."
                         : "Подключайтесь только из доверенной домашней сети. Для доступа из поездки выберите «Подключиться».")
                }
            } else {
                ProfileEditor(connection: connection, editing: $editing)
            }
        }
        .onAppear { if !editing { connection.check() } }
        .onDisappear { connection.cancel() }
    }

    private func service(_ service: Service, available: Bool?) -> some View {
        ControlRow(icon: service.symbol, title: service.title,
                   detail: available.map { $0 ? "Порт доступен" : "Нет ответа" } ?? "Ожидает проверки",
                   tint: service == .screen ? .blue : .teal) {
            if service == .screen {
                Button("Открыть экран") { connection.open(service) }.buttonStyle(.borderedProminent).tint(.blue)
            } else {
                Button("Открыть SSH") { connection.open(service) }
            }
        }
    }

    private func wakeDetail(_ profile: StationProfile) -> String {
        switch profile.wake {
        case .none: return "Пакеты Wake-on-LAN отключены"
        case .lan: return "Через текущую локальную сеть"
        case .relay: return "Через \(profile.relay)"
        }
    }
}

private struct ProfileEditor: View {
    @ObservedObject var connection: Connection
    @Binding var editing: Bool
    @State private var draft = StationProfile()
    @State private var error: String?
    @State private var confirmingRemoval = false

    var body: some View {
        VStack(spacing: 16) {
            Harbor(caption: "Удалённый доступ", title: "Домашний Mac",
                   detail: "Подключение по адресу в локальной сети или VPN")
            HStack(spacing: 16) {
                Text("На станции выберите «Этот Mac» → «Дополнительно» → «Данные для IP» или заполните поля вручную.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button { paste() } label: { Label("Вставить данные", systemImage: "doc.on.clipboard") }
            }
            Panel {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 12) {
                    GridRow {
                        Text("Адрес станции")
                        TextField("100.x.y.z или имя.сеть.ts.net", text: $draft.address)
                    }
                    GridRow {
                        Text("Пользователь")
                        TextField("Короткое имя на домашнем Mac", text: $draft.user)
                    }
                    Divider()
                    GridRow {
                        Text("Пробуждение")
                        Picker("Пробуждение", selection: $draft.wake) {
                            ForEach(WakeMethod.allCases, id: \.self) { Text($0.rawValue) }
                        }.labelsHidden().pickerStyle(.segmented)
                    }
                    if draft.wake != .none {
                        GridRow {
                            Text("MAC-адрес")
                            TextField("00:11:22:33:44:55", text: $draft.mac)
                        }
                    }
                    if draft.wake == .relay {
                        GridRow {
                            Text("SSH-сервер")
                            TextField("user@home-relay", text: $draft.relay)
                        }
                    }
                }
                .textFieldStyle(.roundedBorder)
                .padding(16)
            }
            if let error {
                Hint(text: error, warning: true)
            } else {
                Hint(text: guidance)
            }
            HStack {
                if connection.profile != nil {
                    Button("Удалить", role: .destructive) { confirmingRemoval = true }
                        .confirmationDialog("Удалить данные домашнего Mac?", isPresented: $confirmingRemoval) {
                            Button("Удалить", role: .destructive) {
                                connection.forget()
                                draft = StationProfile()
                                editing = false
                            }
                        }
                }
                Spacer()
                if editing {
                    Button("Отмена") { editing = false }.keyboardShortcut(.cancelAction)
                }
                Button("Сохранить и проверить") {
                    var profile = draft
                    profile.normalize()
                    if let problem = profile.problem {
                        error = problem
                        return
                    }
                    connection.save(profile)
                    editing = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.address.trimmed.isEmpty || draft.user.trimmed.isEmpty)
            }
        }
        .onAppear { draft = connection.profile ?? StationProfile() }
        .onChange(of: draft) { _ in error = nil }
    }

    private var guidance: String {
        switch draft.wake {
        case .none: return "Для доступа через интернет без VPN откройте «Подключиться» и свяжите два Mac."
        case .lan: return "Отправляйте пакет только дома, в одной локальной сети со станцией. Для пробуждения предпочтителен Ethernet."
        case .relay: return "Нужен постоянно включённый узел дома с SSH по ключу и командой wakeonlan. Подробности в справке."
        }
    }

    private func paste() {
        guard let value = NSPasteboard.general.string(forType: .string),
              let profile = StationProfile(invitation: value) else {
            error = "Не удалось прочитать данные. Скопируйте их из раздела «Этот Mac» на станции."
            return
        }
        draft = profile
        error = nil
    }
}
