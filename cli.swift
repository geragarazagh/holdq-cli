// The command line of HoldQ's CLI edition, the only way to set it: there is no window. Run as holdq-cli (a symlink to
// HoldQ.app/Contents/MacOS/HoldQ) or as HoldQ with a command:
//
//   holdq-cli status [--json]     version, running state, whether ⌘Q is held back now, hold duration, key code, Open at Login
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

// Open at Login is a launchd agent (Contents/Library/LaunchAgents/<id>.login.plist in the bundle) that runs this binary
// with --background and KeepAlive {Crashed = true}, Apple's standard way to keep a background app alive: launchd starts it
// again within seconds after a crash (SIGSEGV, SIGBUS, SIGILL, SIGABRT, SIGTRAP), and only then; a clean quit (`stop`,
// Sparkle's install), a Force Quit (SIGKILL) and a logout's SIGTERM leave it down (measured 2026-12-09).
// launchd watches only what it started itself, so while the job is registered the running copy must be the job's own:
// - a copy started any other way (`open`, a double-click, Sparkle's relaunch after an update) exits and has launchd start
//   the job once it is gone; `launchctl kickstart` without -k does nothing when the job already runs, so there is one copy
//   either way. Not while it still runs: a job copy started beside a LaunchServices copy never gets Apple events
//   (measured 2026-12-09: terminate() false, a quit event -600, so `stop` and `login off` could not quit it cleanly);
// - the job's copy quits any other copy still running (an unwatched one started before `login on`).
private var hqJobLabel: String { "\(hqID).login" }
private var hqIsJob: Bool { ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == hqJobLabel }

// Asks launchd to start the login job; false when the job is not loaded (Open at Login off, waiting for approval, or
// launchd refused it), and the caller then runs or starts an unwatched copy, as with Open at Login off.
private func hqKickstart() -> Bool {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    p.arguments = ["kickstart", "gui/\(getuid())/\(hqJobLabel)"]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return false }
    p.waitUntilExit()
    return p.terminationStatus == 0
}

// The same, for a copy that is not the job's: a small shell waits for this process to end, then kickstarts the job, so
// the two copies never overlap (see above). False when the job is not loaded.
private func hqKickstartAfterExit() -> Bool {
    let target = "gui/\(getuid())/\(hqJobLabel)"
    let probe = Process()
    probe.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    probe.arguments = ["print", target]
    probe.standardOutput = FileHandle.nullDevice
    probe.standardError = FileHandle.nullDevice
    do { try probe.run() } catch { return false }
    probe.waitUntilExit()
    guard probe.terminationStatus == 0 else { return false }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = ["-c", "while /bin/kill -0 \"$1\" 2>/dev/null; do /bin/sleep 0.1; done; exec /bin/launchctl kickstart \"$2\"",
                   "sh", String(getpid()), target]
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return false }
    return true
}

// Called when the binary runs as the app (no command): settles which copy runs, as above.
@MainActor func joinLoginJob() {
    if hqIsJob {
        let others = hqOthers()
        others.forEach { $0.terminate() }
        if !hqWait(5, { others.allSatisfy(\.isTerminated) }) { others.forEach { $0.forceTerminate() } }
    } else if hqLogin.status == .enabled, hqKickstartAfterExit() {
        exit(0)
    }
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

// The running app answers `status` itself, over a CFMessagePort named after its bundle id: whether it holds ⌘Q now, by
// which key and at what version. A process in the list proves none of that (a failed registration, a hung copy, a bundle
// replaced under it).
private let hqPort = "\(hqID).status" as CFString
private var hqState: (() -> (key: Int, error: OSStatus, held: Bool))?

@MainActor func serveStatus(_ state: @escaping () -> (key: Int, error: OSStatus, held: Bool)) {
    hqState = state
    let port = CFMessagePortCreateLocal(nil, hqPort, { _, _, _, _ in
        guard let s = hqState?(),
              let d = try? JSONSerialization.data(withJSONObject: ["version": hqVersion,
                                                                   "quitKeyCode": s.key, "error": Int(s.error), "held": s.held, "holdSeconds": holdTime]) else { return nil }
        return Unmanaged.passRetained(d as CFData)
    }, nil, nil)
    if let port { CFRunLoopAddSource(CFRunLoopGetMain(), CFMessagePortCreateRunLoopSource(nil, port, 0), .commonModes) }
}

private func hqAsk(within left: Double) -> [String: Any]? {
    guard let port = CFMessagePortCreateRemote(nil, hqPort) else { return nil }
    var reply: Unmanaged<CFData>?
    guard CFMessagePortSendRequest(port, 0, nil, left / 2, left / 2, CFRunLoopMode.defaultMode.rawValue, &reply) == kCFMessagePortSuccess,
          let data = reply?.takeRetainedValue() else { return nil }
    return (try? JSONSerialization.jsonObject(with: data as Data)) as? [String: Any]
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
    Usage: \(holdqCliName) status [--json]      prints version, running state, whether ⌘Q is held back now, hold
                                         duration, mapped ⌘Q keycode and Open at Login
           \(holdqCliName) login on|off         turns Open at Login on or off
           \(holdqCliName) start | stop         starts HoldQ in the background / quits it
           \(holdqCliName) update               checks for an update now and installs it silently
           \(holdqCliName) --keycode            prints the virtual keycode for ⌘Q in the current layout
           \(holdqCliName) --version | --help
    """
    var guiFlags: Set<String> = ["--login", "--background"]
    #if TRACE
    guiFlags.insert("--dark")
    #endif
    guard let cmd = rest.first else {
        if named || isatty(STDIN_FILENO) != 0 { print(usage); exit(0) }   // the binary of a downloaded image, run in a terminal: no app starts there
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
        // A single dash passes: AppKit takes such arguments (-AppleLanguages …).
        if named || !cmd.hasPrefix("-") || (cmd.hasPrefix("--") && !guiFlags.contains(cmd)) { hqFail(usage) }
        return false
    }
    if cmd != "status" && holdqAnswersForItself() {   // status only reads, so it answers a launchd job too
        hqFail("\(holdqCliName) runs from a terminal or script, not launched as an app or launchd job.")
    }
    switch cmd {
    case "login":
        guard tail.count == 1, let on = ["on": true, "off": false][tail[0]] else { hqFail(usage) }
        let ran = hqRunning()
        // Refused by macOS after the running copy was quit for it: that copy is started again, or nothing would be at work.
        func back() { if ran && !hqRunning() { hqOpen() } }
        do {
            if on {
                if hqLogin.status == .requiresApproval {
                    hqFail("Open at Login waits for approval: System Settings > General > Login Items & Extensions, turn HoldQ on.")
                }
                // The job starts its own copy at once (RunAtLoad). A copy already running is quit first so the two never
                // overlap: after an overlap LaunchServices answered every later `open` of HoldQ with error -600
                // (measured 2026-12-09). Already on: nothing is quit, the job's copy is the running one.
                if hqLogin.status != .enabled && hqRunning() {
                    hqOthers().forEach { $0.terminate() }
                    guard hqWait(10, { !hqRunning() }) else { hqFail("HoldQ did not quit; Open at Login left off.") }
                }
                try hqLogin.register()
            } else if hqLogin.status != .notRegistered {
                // Removing the job makes launchd kill the copy it runs at once, by signal, with no quit path (measured
                // 2026-12-09). Open at Login off asks for no quit (the window's switch never quit HoldQ), so a running
                // copy is quit cleanly first, as `stop` does, and started again after, unwatched as any start with
                // Open at Login off.
                let wasRunning = hqRunning()
                if wasRunning {
                    hqOthers().forEach { $0.terminate() }
                    guard hqWait(10, { !hqRunning() }) else { hqFail("HoldQ did not quit; Open at Login left on.") }
                }
                try hqLogin.unregister()
                if wasRunning { hqOpen() }
            }
        } catch {
            back()
            hqFail("Open at Login could not be turned \(on ? "on" : "off"): \(error.localizedDescription)")
        }
        let now = hqLogin.status == .enabled
        guard now == on else {
            back()
            if on && hqLogin.status == .requiresApproval {
                hqFail("Open at Login waits for approval: System Settings > General > Login Items & Extensions, turn HoldQ on.")
            }
            hqFail("Open at Login is still \(now ? "on" : "off").")
        }
        print("openAtLogin: \(on ? "yes" : "no")"); exit(0)
    case "start":
        guard tail.isEmpty else { hqFail(usage) }
        if !hqRunning() && !(hqLogin.status == .enabled && hqKickstart()) { hqOpen() }
        guard hqWait(10, hqRunning) else { hqFail("HoldQ did not start." + (hqLogin.status == .enabled ? " Its login job may be stuck: \(holdqCliName) login off, then login on." : "")) }
        // Running is not yet holding: the app is asked, as `status` asks it.
        var said: [String: Any]?
        guard hqWait(5, { said = hqAsk(within: 1); return said != nil }) else { hqFail("HoldQ runs but does not answer: \(holdqCliName) stop, then start.") }
        if let error = said?["error"] as? Int, error != 0 { hqFail("HoldQ runs, but macOS refused it ⌘Q (error \(error)): another app may hold it.") }
        print("running: yes")
        print("openAtLogin: \(hqLogin.status == .enabled ? "yes" : "no")"); exit(0)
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
    // A copy just started answers once it is up, a hung one never: 3 s in all.
    let end = CFAbsoluteTimeGetCurrent() + 3
    var app = hqAsk(within: 3)
    while app == nil, hqRunning(), case let left = end - CFAbsoluteTimeGetCurrent(), left > 0.2 { usleep(100_000); app = hqAsk(within: left - 0.1) }
    let version = app?["version"] as? String ?? hqVersion
    let running = app != nil || hqRunning()
    // Asked and not answered is neither: null and "unknown", said on stderr.
    let error = app?["error"] as? Int
    let active: Bool? = app == nil && running ? nil : app?["held"] as? Bool ?? (error == 0)
    if active == nil { FileHandle.standardError.write(Data("HoldQ runs but did not answer within 3 s: hung, or older than 0.3.\n".utf8)) }
    let hold = app?["holdSeconds"] as? Double ?? holdTime
    let code = app?["quitKeyCode"] as? Int ?? quitKeyCode()
    let login = hqLogin.status == .enabled
    if json {
        hqJSON([
            "version": version,
            "running": running,
            "active": active as Any? ?? NSNull(),
            "error": error as Any? ?? NSNull(),
            "letGo": active.map { !$0 && running && error == 0 } as Any? ?? NSNull(),
            "holdSeconds": active == nil ? NSNull() : hold as Any,
            "quitKeyCode": code,
            "openAtLogin": login,
        ])
    }
    print("version: \(version)")
    print("running: \(running ? "yes" : "no")")
    print("active: \(active.map { $0 ? "yes" : "no" } ?? "unknown")\(active == false && error == 0 ? " (a remote desktop or a virtual machine is in front)" : "")")
    if let error, error != 0 { print("error: \(error)") }
    print("holdSeconds: \(active == nil ? "unknown" : "\(hold)")")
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
    let request = ["id": UUID().uuidString]
    let token = center.addObserver(forName: hqUpdateReply, object: nil, queue: .main) { n in
        guard n.userInfo?["id"] as? String == request["id"] else { return }   // another command's replies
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
    // request right after `start` was lost). The id makes the repeats one request for the app, and
    // the app answers only a request that carries one.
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
