import SwiftUI

struct PairingView: View {
    @ObservedObject var link: PeerLink
    @State private var code = ""

    var body: some View {
        VStack(spacing: 16) {
            if link.isStation {
                Harbor(caption: "Этот Mac", title: "Домашняя станция",
                       detail: "Для управления откройте раздел «Этот Mac».")
                Hint(text: "Откройте «Подключиться» на рабочем Mac. Здесь можно настроить доступ и отменить привязку.")
            } else if let pair = link.pair {
                Harbor(caption: "Связанные устройства", title: "Домашний Mac",
                       detail: link.phase == .online ? link.route : link.active ? "Подключаемся…" : "Нет соединения",
                       online: link.phase == .online)
                HStack {
                    Label(pair.account, systemImage: "person.crop.circle")
                    Text("·  \(pair.access)").foregroundStyle(.secondary)
                    Spacer()
                    if link.phase == .online {
                        Button("Проверить") { link.refresh() }.disabled(link.services == nil)
                    }
                    PairActions(link: link)
                }
                Panel {
                    service(.screen, available: link.services?.screen)
                    Divider()
                    service(.ssh, available: link.services?.ssh)
                }
                Hint(text: "После подключения macOS может показать локальный адрес 127.0.0.1. Используйте учётную запись домашнего Mac.")
            } else {
                Harbor(caption: "Удалённый доступ", title: "Связать два Mac",
                       detail: "Одна привязка для рабочего стола и SSH")
                if link.active {
                    Panel {
                        ControlRow(icon: "lock.shield", title: link.phase == .waiting ? "Сверьте код на домашнем Mac" : "Устанавливаем соединение…",
                                   detail: link.phase == .waiting ? "Подтвердите совпадение в течение двух минут." : "Ищем домашнюю станцию по ключу приглашения.") {
                            ProgressView().controlSize(.small)
                        }
                        if link.phase == .waiting { Fingerprint(value: link.fingerprint) }
                    }
                    HStack { Spacer(); Button("Отменить") { link.disconnect() } }
                } else {
                    Panel {
                        ControlRow(icon: "laptopcomputer", title: "На домашнем Mac",
                                   detail: "Откройте «Этот Mac» → «Создать приглашение» и скопируйте его.") { }
                        Divider()
                        VStack(alignment: .leading, spacing: 9) {
                            Text("На этом Mac").fontWeight(.semibold)
                            HStack {
                                SecureField("Приглашение из Homeport", text: $code)
                                    .textFieldStyle(.roundedBorder)
                                    .onChange(of: code) { _ in link.error = nil }
                                Button("Вставить") { code = NSPasteboard.general.string(forType: .string) ?? "" }
                            }
                        }.padding(16)
                    }
                    HStack(spacing: 20) {
                        Hint(text: "Homeport использует сеть iroh. Если прямой путь недоступен, зашифрованные данные идут через публичный ретранслятор.")
                        Button("Связать Mac") {
                            link.join(code)
                            if link.active { code = "" }
                        }
                        .keyboardShortcut(.defaultAction)
                        .disabled(code.trimmed.isEmpty)
                    }
                }
            }
            if let error = link.error { Hint(text: error, warning: true) }
        }
    }

    private func service(_ service: Service, available: Bool?) -> some View {
        let permitted = link.pair?.permits(service) == true
        let status = available.map { $0 ? "Порт доступен" : "Проверьте общий доступ на станции" }
            ?? (link.active ? "Проверяем доступ…" : "Нет соединения")
        return ControlRow(icon: service.symbol, title: service.title,
                   detail: permitted ? status : "Доступ запрещён на станции",
                   tint: service == .screen ? .blue : .teal) {
            Button(service == .screen ? "Открыть экран" : "Открыть SSH") {
                link.open(service)
            }.disabled(!permitted || link.phase != .online || available != true || link.authenticating || link.opening != nil)
        }
    }
}

private struct PairActions: View {
    @ObservedObject var link: PeerLink
    @State private var remove = false

    var body: some View {
        HStack {
            if link.active {
                Button(link.isStation ? "Приостановить" : "Отключиться") { link.disconnect() }
            } else {
                Button(link.isStation ? "Возобновить" : "Подключиться") { link.connect() }
                    .buttonStyle(.borderedProminent)
            }
            Button { remove = true } label: { Image(systemName: "trash") }
                .help("Удалить привязку")
                .confirmationDialog("Удалить привязку на этом Mac?", isPresented: $remove) {
                    Button("Разорвать связь", role: .destructive) { link.forget() }
                } message: {
                    Text("Сеансы Homeport закроются. Для отзыва доступа удалите привязку на домашнем Mac. Системные службы macOS останутся включены.")
                }
        }
    }
}

struct StationPairRow: View {
    @ObservedObject var link: PeerLink
    @State private var sheet = false

    var body: some View {
        ControlRow(icon: "link", title: "Связь через интернет", detail: detail) {
            if link.pair?.hosting == true {
                PairActions(link: link)
            } else if link.pair == nil && !link.active {
                Button("Создать приглашение") { sheet = true }
                    .buttonStyle(.borderedProminent).tint(.blue)
            }
        }
        .sheet(isPresented: $sheet) { InviteSheet(link: link) }
    }

    private var detail: String {
        if let pair = link.pair {
            guard pair.hosting else { return "На этом Mac настроено подключение к другой станции." }
            if link.phase == .serving { return "\(pair.access)  ·  Mac \(pair.peer.prefix(12))" }
            if link.phase == .failed && link.active { return "Нет связи. Повторная попытка через 20 секунд." }
            return link.active ? "Подключаемся к сети…" : link.error ?? "Доступ приостановлен"
        }
        return link.active ? "Идёт привязка устройств" : "Свяжите эту станцию с рабочим Mac без VPN."
    }
}

private struct InviteSheet: View {
    @Environment(\.dismiss) var dismiss
    @ObservedObject var link: PeerLink
    @State private var copied = false
    @State private var screen = true
    @State private var ssh = false

    private var permissions: Int { (screen ? 1 : 0) | (ssh ? 2 : 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Привязка рабочего Mac").font(.title2.bold())
            if link.phase == .confirming {
                Text("Сверьте весь код с рабочим Mac. Если вы не начали привязку или коды отличаются, нажмите «Отмена».")
                Fingerprint(value: link.fingerprint)
                Text(permissions == 3 ? "Разрешить экран и SSH" : screen ? "Разрешить только экран" : "Разрешить только SSH").bold()
                if let error = link.error { Hint(text: error, warning: true) }
            } else if link.phase == .inviting {
                Text("Передайте приглашение на рабочий Mac. Откройте «Подключиться», вставьте его и нажмите «Связать Mac». Приглашение действует до 5 минут.")
                Text(link.invitation).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            } else if link.active {
                HStack { ProgressView().controlSize(.small); Text("Подключаемся к сети iroh…") }
            } else {
                Text("Выберите службы для рабочего Mac. Подтверждение на этой станции потребует Touch ID или пароля macOS.")
                HStack(spacing: 20) {
                    Toggle("Рабочий стол", isOn: $screen)
                    Toggle("Терминал SSH", isOn: $ssh)
                }
                Hint(text: "Разрешения действуют в Homeport. Настройте доступ к системным службам только для своей учётной записи.")
                Hint(text: "Публичная сеть iroh помогает найти Mac и передаёт зашифрованный трафик, когда прямой путь недоступен. Оператор видит сетевые адреса, время и объём передачи.")
                if let error = link.error { Hint(text: error, warning: true) }
            }
            HStack {
                Button("Отмена") { link.disconnect(); dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if link.phase == .confirming {
                    Button("Код совпадает, разрешить") { link.approve() }.buttonStyle(.borderedProminent).disabled(link.authenticating)
                } else if link.phase == .inviting {
                    Button(copied ? "Скопировано" : "Скопировать приглашение") {
                        link.copyInvitation()
                        copied = true
                    }.buttonStyle(.borderedProminent)
                } else if !link.active {
                    Button("Создать") { copied = false; link.invite(permissions: permissions) }
                        .keyboardShortcut(.defaultAction).disabled(permissions == 0)
                }
            }
        }
        .padding(24)
        .frame(width: 472)
        .interactiveDismissDisabled()
        .onChange(of: link.phase) { phase in if phase == .serving { dismiss() } }
        .onDisappear { if link.pair == nil && link.isStation { link.disconnect() } }
    }
}

private struct Fingerprint: View {
    let value: String
    var body: some View {
        Text(value).font(.system(size: 24, weight: .semibold, design: .monospaced)).tracking(3)
            .frame(maxWidth: .infinity).padding(.vertical, 16)
            .background(Color.accentColor.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }
}
