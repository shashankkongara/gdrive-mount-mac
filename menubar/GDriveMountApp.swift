// GDriveMount menu bar app: shows the state of the Google Drive mount and
// controls it. Talks to the gdstream engine's status endpoint and drives the
// `gdrivemount` control script.
import AppKit
import ServiceManagement
import SwiftUI

struct EngineStatus: Decodable {
    struct OpenFile: Decodable, Identifiable {
        let name: String
        let opens: Int
        let cached_mb: Int
        let inflight: Int
        var id: String { name }
    }
    let downloaded_mb: Int
    let typical_connection_mb_s: Double
    let slow_connection_retries: Int
    let errors: Int
    let queued_blocks: Int
    let cache_mb: Int
    let open_files: [OpenFile]?
}

enum Paths {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static let mount = home + "/GDrive"
    static let ctl = home + "/.local/bin/gdrivemount"
    static let log = home + "/Library/Logs/GDriveMount.log"
    static let app = home + "/Library/Application Support/GDriveMount"
    static let reauth = app + "/reauth.command"
}

@MainActor
final class Model: ObservableObject {
    @Published var mounted = false
    @Published var status: EngineStatus?
    @Published var speedMBs = 0.0
    @Published var authProblem = false
    @Published var busy: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled

    private var lastMB: Int?
    private var lastTime = Date()
    private var timer: Timer?

    init() {
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var icon: String {
        if authProblem { return "externaldrive.badge.exclamationmark" }
        if !mounted { return "externaldrive.badge.xmark" }
        if speedMBs >= 0.5 { return "externaldrive.badge.icloud" }
        return "externaldrive.fill"
    }

    var stateText: String {
        if busy != nil { return busy! }
        if authProblem { return "Sign-in needed" }
        return mounted ? "Mounted" : "Not mounted"
    }

    func refresh() {
        Task.detached(priority: .utility) {
            let m = Self.checkMounted()
            let st = await Self.fetchStatus()
            let auth = Self.logShowsAuthError()
            await MainActor.run { self.apply(mounted: m, status: st, auth: auth) }
        }
    }

    private func apply(mounted m: Bool, status st: EngineStatus?, auth: Bool) {
        mounted = m
        authProblem = auth && (st == nil || !m)
        let now = Date()
        if let st, let last = lastMB {
            let dt = now.timeIntervalSince(lastTime)
            if dt > 0 { speedMBs = max(0, Double(st.downloaded_mb - last) / dt) }
        } else {
            speedMBs = 0
        }
        lastMB = st?.downloaded_mb
        lastTime = now
        status = st
    }

    nonisolated static func checkMounted() -> Bool {
        var st = statfs()
        guard statfs(Paths.mount, &st) == 0 else { return false }
        let on = withUnsafePointer(to: &st.f_mntonname) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { String(cString: $0) }
        }
        return on == Paths.mount
    }

    nonisolated static func fetchStatus() async -> EngineStatus? {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:5573/status")!)
        req.timeoutInterval = 1.5
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONDecoder().decode(EngineStatus.self, from: data)
    }

    // Looks at the end of the engine log for an expired/revoked Google login.
    nonisolated static func logShowsAuthError() -> Bool {
        guard let fh = FileHandle(forReadingAtPath: Paths.log) else { return false }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        try? fh.seek(toOffset: size > 8192 ? size - 8192 : 0)
        let tail = String(decoding: fh.readDataToEndOfFile(), as: UTF8.self)
        guard let lastStart = tail.range(of: "gdstream: mounting", options: .backwards) else {
            return tail.contains("invalid_grant") || tail.contains("cannot list drive")
        }
        let since = tail[lastStart.lowerBound...]
        return since.contains("invalid_grant") || since.contains("cannot list drive")
    }

    func run(_ label: String, _ args: [String]) {
        busy = label
        Task.detached {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/bash")
            p.arguments = [Paths.ctl] + args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try? p.run()
            p.waitUntilExit()
            await MainActor.run {
                self.busy = nil
                self.refresh()
            }
        }
    }

    func toggleMount() { mounted ? run("Unmounting…", ["stop"]) : run("Mounting…", ["start"]) }
    func restart() { run("Restarting…", ["restart"]) }
    func clearCache() { run("Clearing cache…", ["clear-cache"]) }
    func openFinder() { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.mount)) }
    func openLog() { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.log)) }
    func signIn() { NSWorkspace.shared.open(URL(fileURLWithPath: Paths.reauth)) }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("launch at login: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct StatRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.callout)
    }
}

struct MenuButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol).frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

struct Panel: View {
    @ObservedObject var model: Model

    var stateColor: Color {
        if model.authProblem { return .orange }
        return model.mounted ? .green : .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "externaldrive.fill.badge.icloud").font(.title2)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Google Drive").font(.headline)
                    Text("~/GDrive · read-only").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Circle().fill(stateColor).frame(width: 8, height: 8)
                    Text(model.stateText).font(.callout)
                }
            }

            if model.authProblem {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Google sign-in expired. Sign in again to reconnect the drive.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Button("Sign in again…", action: model.signIn).controlSize(.small)
                }
                .padding(8)
                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }

            if let st = model.status {
                VStack(spacing: 4) {
                    StatRow(label: "Download speed", value: String(format: "%.1f MB/s", model.speedMBs))
                    StatRow(label: "Cache", value: String(format: "%.1f GB", Double(st.cache_mb) / 1024))
                    StatRow(label: "Per-connection speed", value: String(format: "%.1f MB/s", st.typical_connection_mb_s))
                    if st.errors > 0 { StatRow(label: "Errors", value: "\(st.errors)") }
                }
                if let files = st.open_files, !files.isEmpty {
                    Divider()
                    Text("Playing").font(.caption).foregroundStyle(.secondary)
                    ForEach(files) { f in
                        HStack {
                            Image(systemName: "play.circle").foregroundStyle(.secondary)
                            Text(f.name).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("\(f.cached_mb / 1024 > 0 ? String(format: "%.1f GB", Double(f.cached_mb) / 1024) : "\(f.cached_mb) MB")")
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .font(.callout)
                    }
                }
            } else if model.mounted {
                Text("Engine starting…").font(.callout).foregroundStyle(.secondary)
            }

            Divider()
            VStack(alignment: .leading, spacing: 0) {
                MenuButton(title: "Open in Finder", symbol: "folder", action: model.openFinder)
                    .disabled(!model.mounted)
                MenuButton(title: model.mounted ? "Unmount" : "Mount",
                           symbol: model.mounted ? "eject" : "externaldrive.badge.plus",
                           action: model.toggleMount)
                MenuButton(title: "Restart", symbol: "arrow.clockwise", action: model.restart)
                MenuButton(title: "Clear cache", symbol: "trash", action: model.clearCache)
                MenuButton(title: "Sign in to Google again…", symbol: "person.badge.key", action: model.signIn)
                MenuButton(title: "Show log", symbol: "doc.text.magnifyingglass", action: model.openLog)
            }
            .disabled(model.busy != nil)

            Divider()
            Toggle("Open menu bar app at login", isOn: Binding(
                get: { model.launchAtLogin },
                set: { model.setLaunchAtLogin($0) }))
                .toggleStyle(.checkbox).font(.callout)
            HStack {
                Text("The drive mounts at login by itself.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.controlSize(.small)
            }
        }
        .padding(14)
        .frame(width: 330)
    }
}

@main
struct GDriveMountApp: App {
    @StateObject private var model = Model()
    var body: some Scene {
        MenuBarExtra {
            Panel(model: model)
        } label: {
            Image(systemName: model.icon)
        }
        .menuBarExtraStyle(.window)
    }
}
