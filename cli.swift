// The command line of HoldQ's CLI edition, the only way to set it: there is no window. Run as holdq-cli (a symlink to
// HoldQ.app/Contents/MacOS/HoldQ) or as HoldQ with a command:
//
//   holdq-cli status [--json]     version, running state, hold duration, ⌘Q key code, Open at Login
//   holdq-cli login on|off        Open at Login (the window's switch)
//   holdq-cli start | stop        start it in the background / quit it (the window's Quit)
//   holdq-cli update              check for an update now and install it silently (the window's Check for Updates…)
//   holdq-cli --keycode           the virtual key code ⌘Q is taken from in the current layout
//   holdq-cli --version | --help
//
// status and --keycode answer the same as the windowed HoldQ's holdq-cli (github.com/geragarazagh/holdq).
// The app itself is started with no command (double-click, `open`, the login agent) and just runs in the background.

import AppKit
import ServiceManagement

private let holdqCliName = "holdq-cli"

private let hqAppBundle: Bundle = {
    // executableURL, not argv[0]: run by name from PATH (the Homebrew symlink) argv[0] is the bare name, and the bundle
    // three levels above it is the current folder's, not the app's (measured 2026-11-23: version 0, settings unread).
    let real = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let appURL = real.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return Bundle(url: appURL) ?? .main
}()

private var hqID: String { hqAppBundle.bundleIdentifier ?? "com.geragaraza.holdq" }
private var hqVersion: String { hqAppBundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

// Distributed notifications between holdq-cli and the running app (updates.swift answers them).
let hqUpdateRequest = Notification.Name("com.geragaraza.holdq.cli.update")
let hqUpdateReply = Notification.Name("com.geragaraza.holdq.cli.update.reply")

// Open at Login is a launchd agent (Contents/Library/LaunchAgents in the bundle) that passes --login. The agent's copy
// only starts the app through `open` and exits, because launchd kills what it started when the agent is unregistered,
// and `login off` would take the running app down with it (the windowed HoldQ's way, dev notes «Open at Login»).
func startInBackgroundIfAtLogin() {
    guard CommandLine.arguments.contains("--login") else { return }
    if !hqRunning() { hqOpen() }
    exit(0)
}

private func holdqAnswersForItself() -> Bool {
    typealias Lookup = @convention(c) (pid_t) -> pid_t
    let me = getpid()
    if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") {
        let r = unsafeBitCast(f, to: Lookup.self)(me)
        if r > 0 { return r == me }
    }
    return getppid() == 1
}

private func hqFail(_ s: String) -> Never {
    FileHandle.standardError.write(Data((s + "\n").utf8))
    exit(1)
}

private func hqJSON(_ obj: Any) -> Never {
    guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
          let text = String(data: data, encoding: .utf8) else { hqFail("Could not encode JSON.") }
    print(text)
    exit(0)
}

private func hqOthers() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: hqID).filter { $0.processIdentifier != getpid() }
}

private func hqRunning() -> Bool { !hqOthers().isEmpty }

// `open -g`: started by LaunchServices like a double-click, so it is a normal app process, not a child of this one.
private func hqOpen() {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g", hqAppBundle.bundlePath, "--args", "--background"]
    try? p.run()
    p.waitUntilExit()
}

// Runs the main run loop until `done` or the time is up; true when done.
@MainActor private func hqWait(_ seconds: Double, _ done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        if done() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
    return done()
}

private var hqLogin: SMAppService { SMAppService.agent(plistName: "\(hqID).login.plist") }

@MainActor func runHoldQCLI(_ rawArgs: [String]) -> Bool {
    let exe = hqAppBundle.object(forInfoDictionaryKey: "CFBundleExecutable") as? String ?? "HoldQ"
    let named = URL(fileURLWithPath: rawArgs[0]).lastPathComponent != exe
    let rest = Array(rawArgs.dropFirst())
    let usage = """
    Usage: \(holdqCliName) status [--json]      prints version, running state, hold duration and mapped ⌘Q keycode
           \(holdqCliName) login on|off         turns Open at Login on or off
           \(holdqCliName) start | stop         starts HoldQ in the background / quits it
           \(holdqCliName) update               checks for an update now and installs it silently
           \(holdqCliName) --keycode            prints the virtual keycode for ⌘Q in the current layout
           \(holdqCliName) --version | --help
    """
    let guiFlags: Set<String> = ["--login", "--background", "--dark"]
    guard let cmd = rest.first else {
        if named { print(usage); exit(0) }
        return false
    }
    let tail = Array(rest.dropFirst())
    switch cmd {
    case "--help", "-h":
        print(usage); exit(0)
    case "--version", "-V":
        print("HoldQ \(hqVersion)"); exit(0)
    case "--keycode":
        guard tail.isEmpty else { hqFail(usage) }
        print(quitKeyCode()); exit(0)
    case "status", "login", "start", "stop", "update":
        break
    default:
        if named || (cmd.hasPrefix("--") && !guiFlags.contains(cmd)) { hqFail(usage) }
        return false
    }
    if holdqAnswersForItself() {
        hqFail("\(holdqCliName) runs from a terminal or script, not launched as an app or launchd job.")
    }
    switch cmd {
    case "login":
        guard tail.count == 1, let on = ["on": true, "off": false][tail[0]] else { hqFail(usage) }
        do {
            if on {
                if hqLogin.status == .requiresApproval {
                    hqFail("Open at Login waits for approval: System Settings > General > Login Items & Extensions, turn HoldQ on.")
                }
                try hqLogin.register()
            } else if hqLogin.status != .notRegistered {
                try hqLogin.unregister()
            }
        } catch {
            hqFail("Open at Login could not be turned \(on ? "on" : "off"): \(error.localizedDescription)")
        }
        let now = hqLogin.status == .enabled
        guard now == on else { hqFail("Open at Login is still \(now ? "on" : "off").") }
        print("openAtLogin: \(on ? "yes" : "no")"); exit(0)
    case "start":
        guard tail.isEmpty else { hqFail(usage) }
        if !hqRunning() { hqOpen() }
        guard hqWait(10, hqRunning) else { hqFail("HoldQ did not start.") }
        print("running: yes"); exit(0)
    case "stop":
        guard tail.isEmpty else { hqFail(usage) }
        hqOthers().forEach { $0.terminate() }
        if !hqWait(5, { !hqRunning() }) { hqOthers().forEach { $0.forceTerminate() } }
        guard hqWait(5, { !hqRunning() }) else { hqFail("HoldQ did not quit.") }
        print("running: no"); exit(0)
    case "update":
        guard tail.isEmpty else { hqFail(usage) }
        hqUpdate()
    default:
        break
    }
    let json = tail == ["--json"]
    guard tail.isEmpty || json else { hqFail(usage) }
    let running = hqRunning()
    let code = quitKeyCode()
    let login = hqLogin.status == .enabled
    if json {
        hqJSON([
            "version": hqVersion,
            "running": running,
            "holdSeconds": holdTime,
            "quitKeyCode": code,
            "openAtLogin": login,
        ])
    }
    print("version: \(hqVersion)")
    print("running: \(running ? "yes" : "no")")
    print("holdSeconds: \(holdTime)")
    print("quitKeyCode: \(code)")
    print("openAtLogin: \(login ? "yes" : "no")")
    exit(0)
}

// The running app owns its updater (one Sparkle per app, and the install replaces the bundle it runs from), so the
// check is asked of it; its replies are printed as they come. An installed update restarts HoldQ by itself.
@MainActor private func hqUpdate() -> Never {
    guard hqRunning() else { hqFail("HoldQ is not running; start it first: \(holdqCliName) start") }
    let before = hqVersion
    let center = DistributedNotificationCenter.default()
    var finished = false, heard = false, failed = false, installing: String?
    let token = center.addObserver(forName: hqUpdateReply, object: nil, queue: .main) { n in
        let text = n.userInfo?["message"] as? String ?? ""
        let state = n.userInfo?["state"] as? String ?? ""
        MainActor.assumeIsolated {
            print(text)
            heard = true
            if state == "installing" { installing = n.userInfo?["version"] as? String }
            if state == "error" { failed = true }
            if state != "progress" { finished = true }
        }
    }
    // Sent again every second until the first reply: an app just started may not listen yet (measured 2026-12-09: a
    // request right after `start` was lost). The id makes the repeats one request for the app.
    let request = ["id": UUID().uuidString]
    var sent = Date.distantPast
    let answered = hqWait(180) {
        if !heard && Date().timeIntervalSince(sent) >= 1 {
            center.postNotificationName(hqUpdateRequest, object: nil, userInfo: request, deliverImmediately: true)
            sent = Date()
        }
        return finished
    }
    center.removeObserver(token)
    guard answered else { hqFail("No answer from HoldQ in 3 minutes.") }
    if failed { exit(1) }
    guard let installing else { exit(0) }
    // The bundle on disk carries the new version and a new process runs from it.
    let plist = hqAppBundle.bundleURL.appendingPathComponent("Contents/Info.plist")
    let updated = hqWait(120) {
        let v = (NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String) ?? before
        return v != before && hqRunning()
    }
    guard updated else { hqFail("The update to \(installing) did not finish in 2 minutes.") }
    print("Updated to \(installing); running.")
    exit(0)
}
