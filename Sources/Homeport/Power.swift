import Foundation

struct Power {
    let pluggedIn: Bool
    let sleepDisabled: Bool
    let idleSleepOff: Bool
    let wakeOnNetwork: Bool

    static func read() async -> Power {
        let adapter = pmset("custom").components(separatedBy: "AC Power:").dropFirst().first ?? ""
        return Power(
            pluggedIn: pmset("batt").contains("'AC Power'"),
            sleepDisabled: pmset().containsSetting("SleepDisabled", "1"),
            idleSleepOff: adapter.containsSetting("sleep", "0"),
            wakeOnNetwork: adapter.containsSetting("womp", "1")
        )
    }

    private static func pmset(_ query: String? = nil) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-g"] + (query.map { [$0] } ?? [])
        let pipe = Pipe()
        process.standardOutput = pipe
        guard (try? process.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

private extension String {
    func containsSetting(_ key: String, _ value: String) -> Bool {
        split(whereSeparator: \.isNewline).contains { line in
            let fields = line.split(whereSeparator: \.isWhitespace)
            return fields.count >= 2 && fields[0] == key && fields[1] == value
        }
    }
}

@MainActor
final class LidSession: ObservableObject {
    enum Phase { case idle, authorizing, running, stopping }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var message: String?
    private var marker: Process?

    func start() {
        guard phase == .idle else { return }
        phase = .authorizing
        message = nil

        // -w ties the marker to this app, including when the app crashes.
        let token = Process()
        token.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        token.arguments = ["-s", "-w", String(ProcessInfo.processInfo.processIdentifier)]
        let supervisor = Process()
        do {
            try token.run()
            marker = token
            supervisor.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            supervisor.arguments = [
                "-e", "on run argv",
                "-e", "do shell script (item 1 of argv) with administrator privileges",
                "-e", "end run", Self.guardScript(pid: token.processIdentifier)
            ]
            supervisor.standardOutput = FileHandle.nullDevice
            supervisor.standardError = FileHandle.nullDevice
            try supervisor.run()
        } catch {
            if token.isRunning { token.terminate() }
            phase = .idle
            message = "Не удалось запустить контроль питания."
            return
        }

        Task {
            while supervisor.isRunning {
                if phase == .authorizing, await Power.read().sleepDisabled, supervisor.isRunning {
                    phase = .running
                }
                try? await Task.sleep(for: .seconds(phase == .running ? 5 : 1))
            }
            if token.isRunning { token.terminate() }
            marker = nil
            let power = await Power.read()
            if power.sleepDisabled {
                message = "Сон остался отключён. Проверьте pmset -g и инструкцию по восстановлению в справке."
            } else if supervisor.terminationStatus != 0 {
                message = "Режим не включён. Проверьте питание, разрешение администратора и поддержку pmset."
            } else if phase != .stopping {
                message = "Контроль питания завершён. Проверьте подключение зарядки."
            }
            phase = .idle
        }
    }

    func stop() {
        guard let marker, marker.isRunning else { return }
        phase = .stopping
        marker.terminate()
    }

    // Only the PID allocated by macOS is interpolated. No files or user input
    // are executed with elevated privileges. Never clear a pre-existing override.
    private static func guardScript(pid: Int32) -> String {
        """
        export LC_ALL=C
        on_ac() { /usr/bin/pmset -g batt | /usr/bin/grep -q 'AC Power'; }
        disabled() { /usr/bin/pmset -g | /usr/bin/grep -Eq '^[[:space:]]*SleepDisabled[[:space:]]+1'; }
        active() { kill -0 \(pid) 2>/dev/null && kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null && on_ac; }
        active || exit 1
        /usr/bin/pmset -g | /usr/bin/grep -q 'System-wide power settings' || exit 1
        if disabled; then exit 1; fi
        trap '/usr/bin/pmset -a disablesleep 0' EXIT
        trap 'exit 1' HUP TERM INT
        /usr/bin/pmset -a disablesleep 1 && disabled || exit 1
        while active && disabled; do /bin/sleep 5; done
        """
    }
}
