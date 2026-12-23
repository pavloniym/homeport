import AppKit
import SwiftUI

@MainActor
final class Station: ObservableObject {
    @Published private(set) var interfaces: [Interface] = []
    @Published private(set) var services: Services?
    @Published private(set) var networkListeners: Set<UInt16>?
    @Published private(set) var power: Power?
    @Published var selectedLAN = ""
    @Published var selectedVPN = ""
    @Published var copied = false

    var adapters: [Interface] { interfaces.filter { !$0.isVPN } }
    var tunnels: [Interface] { interfaces.filter { $0.isVPN && StationProfile.isTailnet($0.address) } }
    var lan: Interface? { adapters.first { $0.id == selectedLAN } ?? adapters.first }
    var tunnel: Interface? { tunnels.first { $0.id == selectedVPN } ?? tunnels.first }
    var address: String? { tunnel?.address ?? lan?.address }
    var account: String { NSUserName() }

    func refresh() async {
        interfaces = Interface.active()
        selectedLAN = lan?.id ?? ""
        selectedVPN = tunnel?.id ?? ""
        power = await Power.read()
        guard !Task.isCancelled else { return }
        services = nil
        async let check = Services.check("127.0.0.1")
        let listeners = await Self.listeningPorts()
        let result = await check
        if !Task.isCancelled {
            services = result
            networkListeners = listeners
        }
    }

    // Read local listen queues only. A network bind is not evidence that
    // any particular route or firewall permits a connection.
    nonisolated private static func listeningPorts() async -> Set<UInt16>? {
        let netstat = Process()
        netstat.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        netstat.arguments = ["-anL", "-p", "tcp"]
        netstat.environment = ["LC_ALL": "C"]
        let output = Pipe()
        netstat.standardOutput = output
        netstat.standardError = FileHandle.nullDevice
        do { try netstat.run() } catch { return nil }
        let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        netstat.waitUntilExit()
        guard netstat.terminationStatus == 0, lines.contains("Local Address") else { return nil }
        var result = Set<UInt16>()
        for line in lines.split(whereSeparator: \.isNewline) {
            let columns = line.split(whereSeparator: \.isWhitespace)
            guard columns.count >= 2, columns[0].contains("/") else { continue }
            let address = columns[1]
            guard let dot = address.lastIndex(of: "."),
                  let port = UInt16(address[address.index(after: dot)...]),
                  port == 22 || port == 5900 else { continue }
            let host = address[..<dot]
            if !host.hasPrefix("127.") && host != "::1" { result.insert(port) }
        }
        return result
    }

    func copy() {
        guard let address else { return }
        let destination = "\(account)@\(address)"
        let data = [destination, lan?.mac ?? ""].joined(separator: " ").trimmed
        let board = NSPasteboard.general
        board.clearContents()
        copied = board.setString(StationProfile(invitation: data) == nil ? destination : data, forType: .string)
        Task {
            try? await Task.sleep(for: .seconds(3))
            copied = false
        }
    }

    static func settings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.\(pane)")!)
    }
}
