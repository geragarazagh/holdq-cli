// HoldQ, the CLI edition: ⌘Q quits an app only when held for a second; a short press quits nothing.
// The same function as the windowed HoldQ (github.com/geragarazagh/holdq), with no window at all: everything the
// window did is a command of holdq-cli (cli.swift), and updates install themselves silently (updates.swift).
// Apple parts only, no permission of any kind: a Carbon hot key and NSRunningApplication.terminate().
// No network but Sparkle's daily feed check, no logs, no files of its own.
//
// Why it is built this way:
// - ⌘Q is taken as a Carbon hot key (RegisterEventHotKey). A registered hot key reaches the hot key's
//   owner before any app sees it as a key press, it reports both press and release, and it needs no
//   Accessibility (since macOS 27 «Device Control and Data Access»), no Input Monitoring. The older
//   apps of this kind (SlowQuitApps and its forks) use an event tap, which needs that permission and
//   broke on new systems (their issues 97, 99, 101, 102).
// - The hold quits the frontmost app, the one a ⌘Q would have gone to, through
//   NSRunningApplication.terminate(): the quit Apple Event, the same request as File > Quit, so the
//   app still asks about unsaved work. Finder has no Quit in its menu unless QuitMenuItem is set, so
//   there a hold does nothing, as ⌘Q does; the same over macOS's own background helpers (a permission prompt).
// - The key is the one that gives "q" with ⌘ held in the current layout: the physical Q in QWERTY, ABC,
//   Russian, Ukrainian; the right key in Dvorak and the like. A layout with no Latin letters even under ⌘
//   gives way to the last Latin one. Looked up again when the layout changes.
// - An app in the middle of a call, an export or a film is named busy in the sign (busy.swift); the hold is the same.
// - A remote desktop or a virtual machine in front gets ⌘Q itself (remote.swift).
// - ⌘⇧Q (Log Out) and ⌥⌘Q (Quit and keep windows) are other combinations and stay untouched.
//
// Check the key lookup without starting the app: holdq-cli --keycode  prints the key code ⌘Q is taken from.

import AppKit
import Carbon.HIToolbox

let holdTime: TimeInterval = 1.0

// The virtual key that gives "q" with ⌘ held: in the current layout first (Russian has its own Latin letters under ⌘,
// whatever Latin layout was used before it), then in the last ASCII-capable one.
func quitKeyCode() -> Int {
    for copy in [TISCopyCurrentKeyboardLayoutInputSource, TISCopyCurrentASCIICapableKeyboardLayoutInputSource] {
        if let source = copy()?.takeRetainedValue(), let key = quitKeyCode(in: source) { return key }
    }
    return kVK_ANSI_Q
}

private func quitKeyCode(in source: TISInputSource) -> Int? {
    guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
    let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
    return withExtendedLifetime((source, data)) { quitKeyCode(inLayout: data) }
}

private func quitKeyCode(inLayout data: CFData) -> Int? {
    let layout = unsafeBitCast(CFDataGetBytePtr(data), to: UnsafePointer<UCKeyboardLayout>.self)
    for key in 0..<128 {
        var dead: UInt32 = 0, count = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(layout, UInt16(key), UInt16(kUCKeyActionDown), UInt32(cmdKey >> 8) & 0xFF, UInt32(LMGetKbdType()),
                                    OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &count, &chars)
        if status == noErr, String(utf16CodeUnits: chars, count: count).lowercased() == "q" { return key }
    }
    return nil
}

// Test builds only (TRACE=1 ./build): every 4 ms while the sign is up, the time, the ring as drawn (presentation
// layer) and the window's alpha go to stderr; also press, release and quit. Release builds have none of this.
#if TRACE
func trace(_ s: String) { FileHandle.standardError.write("\(String(format: "%.4f", CACurrentMediaTime())) \(s)\n".data(using: .utf8)!) }
#endif

// Carbon's handler is a C function and can capture nothing.
private var onKey: ((Bool) -> Void)?

// The small sign in the middle of the screen while ⌘Q is held: the app's icon, a ring that fills in a
// second, and its line. 260 x 168 pt: line 18 + gap 18 + ring 88 (84 across + its 4 pt stroke) = 124, so 22 pt above
// and below; the ring clears the 64 pt icon by 10 pt. A line too long for 236 pt (the ru and uk ones with most app
// names, seen 2026-11-10: «Удерживать ⌘Q,…ить Калькулятор») goes on two lines and the sign grows by the second one;
// only a name too long even for two lines is cut at its end. It takes no clicks and never becomes key.
@MainActor final class HUD {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 168), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    let icon = NSImageView(frame: NSRect(x: 98, y: 70, width: 64, height: 64))
    let label = NSTextField(labelWithString: "")
    let ring = CAShapeLayer(), track = CAShapeLayer(), ringHost = CALayer()
    // Under the ring and the line: the material alone turns mid-grey over a window of the other brightness, and white text
    // on it fell to 2.6:1 (a white window under the dark sign, 27, 2026-12-17).
    let tint = CALayer()

    init() {
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle, .transient]
        let blur = NSVisualEffectView(frame: panel.contentView!.bounds)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        // Rounded through the view's mask image, Apple's way for a visual effect view: a layer corner radius left
        // the window's square corners and shadow showing (seen on macOS 26).
        blur.maskImage = NSImage(size: NSSize(width: 37, height: 37), flipped: false) { r in
            NSColor.black.setFill(); NSBezierPath(roundedRect: r, xRadius: 18, yRadius: 18).fill(); return true
        }
        blur.maskImage?.capInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        blur.maskImage?.resizingMode = .stretch
        blur.wantsLayer = true
        panel.contentView = blur

        // From twelve o'clock clockwise, like a clock hand (the layer's y axis points up). The ring lives in its own
        // 88 pt layer, so a two-line sign only moves that layer up.
        let path = CGMutablePath()
        path.addArc(center: CGPoint(x: 44, y: 44), radius: 42, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi, clockwise: true)
        for layer in [track, ring] {
            layer.path = path
            layer.fillColor = nil
            layer.lineWidth = 4
            layer.lineCap = .round
            ringHost.addSublayer(layer)
        }
        ring.strokeEnd = 0
        tint.cornerRadius = 18
        tint.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        tint.frame = blur.bounds
        blur.layer?.addSublayer(tint)
        blur.layer?.addSublayer(ringHost)
        blur.addSubview(icon)
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = true
        blur.addSubview(label)
    }

    // start: CACurrentMediaTime() of the press. The ring and the quit timer both count from it, so the ring is
    // full exactly when the app is told to quit, never before.
    func show(_ app: NSRunningApplication, line: String, start: CFTimeInterval) {
        // The icon NSRunningApplication gives is small (32 pt) and an image view never enlarges by default.
        let image = app.icon?.copy() as? NSImage
        image?.size = NSSize(width: 64, height: 64)
        icon.image = image
        icon.imageScaling = .scaleProportionallyUpOrDown
        label.stringValue = line
        announce(line)
        // One line takes 18 pt; when the line needs more, a second line adds the font's own line height and the
        // sign grows by it (at most two lines: maximumNumberOfLines cuts the rest).
        let one: CGFloat = 18
        let need = label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: 236, height: 1000)).height
        let extra = need > one + 1 ? ceil(NSLayoutManager().defaultLineHeight(for: label.font!)) : 0
        panel.setContentSize(NSSize(width: 260, height: 168 + extra))
        label.frame = NSRect(x: 12, y: 22, width: 236, height: one + extra)
        icon.frame.origin.y = 70 + extra
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ringHost.frame = CGRect(x: 86, y: 58 + extra, width: 88, height: 88)
        CATransaction.commit()
        // The screen with the active window: NSScreen.main, where every display has Spaces of its own (macOS's default). With
        // that off it is always the one with the menu bar, so there the front window is looked up in the window list (its
        // owner and place need no permission).
        let screen = Self.screen(of: app.processIdentifier) ?? NSScreen.main ?? NSScreen.screens.first
        if let f = screen?.frame {
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.minY + f.height * 0.42 - panel.frame.height / 2))
        }
        // The label colour resolved in the sign's own appearance: resolved outside it, it came out black on the dark
        // sign of an app drawn dark (seen 2026-11-10 in a test build); the system theme happened to hide this.
        panel.contentView!.effectiveAppearance.performAsCurrentDrawingAppearance {
            ring.strokeColor = NSColor.labelColor.withAlphaComponent(0.9).cgColor
            track.strokeColor = NSColor.labelColor.withAlphaComponent(0.18).cgColor
        }
        let dark = panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tint.backgroundColor = CGColor(gray: dark ? 0 : 1, alpha: 0.45)
        CATransaction.commit()
        // An empty ring before the window shows, flushed to the window server at once: otherwise the first frame of
        // a new press could show the last one's ring (seen on 26).
        ring.removeAllAnimations()
        CATransaction.begin(); CATransaction.setDisableActions(true); ring.strokeEnd = 0; CATransaction.commit()
        let fill = CABasicAnimation(keyPath: "strokeEnd")
        fill.fromValue = 0; fill.toValue = 1; fill.duration = holdTime
        fill.beginTime = ring.convertTime(start, from: nil)
        fill.fillMode = .both
        fill.isRemovedOnCompletion = false
        fill.timingFunction = CAMediaTimingFunction(name: .linear)
        ring.add(fill, forKey: "fill")
        CATransaction.flush()
        // A press during the fade of the last sign: a zero-length animation replaces that fade.
        NSAnimationContext.runAnimationGroup { c in c.duration = 0; panel.animator().alphaValue = 1 }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        panel.invalidateShadow()
        #if TRACE
        trace("show start=\(String(format: "%.4f", start))")
        probe?.invalidate()
        let p = Timer(timeInterval: 0.004, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.panel.isVisible else { return }
                trace("ring \(String(format: "%.3f", self.ring.presentation()?.strokeEnd ?? -1)) alpha \(String(format: "%.3f", self.panel.alphaValue))")
            }
        }
        RunLoop.main.add(p, forMode: .common); probe = p
        #endif
    }
    #if TRACE
    var probe: Timer?
    #endif

    static func screen(of pid: pid_t) -> NSScreen? {
        guard NSScreen.screens.count > 1, !NSScreen.screensHaveSeparateSpaces, let top = NSScreen.screens.first?.frame.maxY,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let r = list.lazy.filter({ ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
                                         && ($0[kCGWindowAlpha as String] as? Double ?? 1) > 0 })
                  .compactMap({ ($0[kCGWindowBounds as String] as? NSDictionary).flatMap { CGRect(dictionaryRepresentation: $0) } })
                  .first(where: { $0.width > 80 && $0.height > 60 }) else { return nil }   // no helper windows
        let mid = NSPoint(x: r.midX, y: top - r.midY)   // the list counts from the top, AppKit from the bottom
        return NSScreen.screens.first { $0.frame.contains(mid) }
    }

    // The sign never becomes key, so VoiceOver would not read it: its line is said as an announcement.
    private func announce(_ line: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: line, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    // quit: the hold reached its second and the app was told to quit; the ring shows full while the sign fades.
    // Otherwise the ring stays where it was at the release and fades from there: a full ring means only a quit.
    // (Removing the animation alone would show the layer's own value, which is why the ring once jumped to full.)
    // The window server draws a frame ahead of the app's clock, so the value at the release is up to one frame
    // behind what is already on screen: the ring would step back a little (measured on the 14 and 26 machines,
    // 0.005 and 0.017 of the circle). It stops one frame further instead, and never at full.
    func hide(quit: Bool) {
        let frame = 1.0 / Double(max(panel.screen?.maximumFramesPerSecond ?? 60, 30)) / holdTime
        let shown = quit ? 1 : min((ring.presentation()?.strokeEnd ?? 0) + frame, 0.99)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        ring.strokeEnd = shown
        ring.removeAllAnimations()
        CATransaction.commit()
        NSAnimationContext.runAnimationGroup({ c in
            // Released early: ease-in, so the stopped ring stays readable for a moment before it goes.
            c.duration = quit ? 0.15 : 0.25
            c.timingFunction = CAMediaTimingFunction(name: quit ? .easeOut : .easeIn)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.panel.alphaValue == 0 else { return }
                self.panel.orderOut(nil)
            }
        })
    }
}

@MainActor final class App: NSObject, NSApplicationDelegate {
    var hotKey: EventHotKeyRef?
    var key = kVK_ANSI_Q
    let hud = HUD()
    var target: NSRunningApplication?
    var timer: Timer?
    var holding = false
    private var keyDown = false   // Q is still down since the press macOS told of
    private var handlerError: OSStatus = noErr
    var keyError: OSStatus = noErr   // of the last registration; `holdq-cli status` says it
    private var saidKeyError = false   // once a fault: it is asked for again at every change of app

    func applicationDidFinishLaunching(_ n: Notification) {
        onKey = { [weak self] down in self?.key(down: down) }
        var specs = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        handlerError = InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            // Through the run loop, not the main queue: an alert opened from a block of that queue (Sparkle's own too) holds the
            // queue until it is closed, and ⌘Q would be dead in every app meanwhile.
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) { onKey?(down) }
            CFRunLoopWakeUp(CFRunLoopGetMain())
            return noErr
        }, 2, &specs, nil, nil)
        register()
        // At once, also while HoldQ is in the background: AppKit holds these notifications back from an inactive app.
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(layoutChanged),
                                                            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
                                                            object: nil, suspensionBehavior: .deliverImmediately)
        // Another app came to the front during the hold: what was held for the old one quits nothing. Not through the main queue
        // (posted on the main thread as it is), which an open alert can hold.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] n in
            let pid = (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.holding, pid != self.target?.processIdentifier { self.release(quitIfDue: false) }
                self.register()   // left to a remote desktop, taken back after it; one macOS refused is asked for again
            }
        }
        Updates.shared.start()
        serveStatus { [weak self] in (self?.key ?? 0, self?.keyError ?? noErr, self?.hotKey != nil) }
    }

    // Opened again (double-click, `open`) while running: there is no window to show, so nothing happens.
    func applicationShouldHandleReopen(_ a: NSApplication, hasVisibleWindows: Bool) -> Bool { false }

    @objc func layoutChanged() { register() }

    private var letGo: Timer?

    func register() {
        // In a remote desktop or a virtual machine ⌘Q belongs to the computer on the screen, and a hot key cannot be passed on
        // once taken: while such an app is in front it is let go.
        if isRemoteScreen(NSWorkspace.shared.frontmostApplication?.bundleIdentifier) {
            release(quitIfDue: false)
            // The hold has just quit the app before it and ⌘Q is still down: let go now, its repeats would reach this app as
            // plain presses and quit it too. So not before one of the two keys is up.
            if hotKey != nil, keyDown, CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) {
                if letGo == nil {
                    let t = Timer(timeInterval: 0.02, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.letGo = nil; self?.register() } }
                    RunLoop.main.add(t, forMode: .common); letGo = t
                }
                return
            }
            if let hotKey { UnregisterEventHotKey(hotKey) }
            hotKey = nil; keyDown = false; keyError = handlerError
            return
        }
        let code = quitKeyCode()
        if hotKey != nil && code == key { return }
        release(quitIfDue: false)   // the old key's release would never be reported
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil; keyDown = false
        key = code
        let id = EventHotKeyID(signature: OSType(0x484F_4C44), id: 1)   // 'HOLD'
        // Without the handler a taken ⌘Q would be dead in every app.
        keyError = handlerError != noErr ? handlerError : RegisterEventHotKey(UInt32(code), UInt32(cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
        // No window to say it in: the fault goes to stderr (Console, or the terminal it was started from).
        if keyError == noErr { saidKeyError = false }
        else if !saidKeyError { saidKeyError = true; FileHandle.standardError.write(Data("HoldQ: ⌘Q can’t be used (error \(keyError))\n".utf8)) }
    }

    func key(down: Bool) {
        keyDown = down
        if down { press() } else { release(quitIfDue: false) }
    }

    func press() {
        guard !holding else { return }   // a held key may report its press again
        guard let app = NSWorkspace.shared.frontmostApplication else { return }
        if isRemoteScreen(app.bundleIdentifier) { register(); return }   // pressed before the news of the change of app came
        guard quits(app) else { return }
        holding = true
        target = app
        let start = CACurrentMediaTime()
        let name = app.localizedName ?? ""
        hud.show(app, line: isBusy(app.processIdentifier) ? "\(name) is busy. Hold ⌘Q to quit" : "Hold ⌘Q to quit \(name)", start: start)
        // Every display frame (120 Hz on ProMotion): ⌘ still held, and the second is up. Tolerance 0, so the quit
        // comes at most one frame after the ring is drawn full.
        var last = start, notBefore = start + holdTime, graces = 0
        let t = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // ⌘ let go while Q stays down: a ⌘Q is no longer held.
                if !CGEventSource.flagsState(.combinedSessionState).contains(.maskCommand) { self.release(quitIfDue: false); return }
                // After a stall of the main thread Q's release may still wait in the queue: 0.1 s for it to arrive. (Asking
                // the system whether Q is down needs Input Monitoring: without it keyState says no, 13 and 27, 2026-12-17.)
                let now = CACurrentMediaTime()
                if now - last > 0.1, now + 0.1 > notBefore, graces < 3 { graces += 1; notBefore = now + 0.1 }   // three at most: on a Mac slow all along it would never end
                last = now
                if now >= notBefore { self.release(quitIfDue: true) }
            }
        }
        t.tolerance = 0
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func release(quitIfDue: Bool) {
        guard holding else { return }
        #if TRACE
        trace(quitIfDue ? "quit" : "release")
        #endif
        holding = false
        timer?.invalidate(); timer = nil
        hud.hide(quit: quitIfDue)
        if quitIfDue { target?.terminate() }
        target = nil
    }

    // Whether ⌘Q would quit this app. Finder shows no Quit item unless a person turned it on; macOS's own helpers with no
    // Dock icon (permission prompts, the login window) have none.
    func quits(_ app: NSRunningApplication) -> Bool {
        if app.bundleIdentifier == "com.apple.finder" {
            return UserDefaults(suiteName: "com.apple.finder")?.bool(forKey: "QuitMenuItem") ?? false
        }
        if app.activationPolicy != .regular, app.bundleURL?.path.hasPrefix("/System/Library/") == true { return false }
        return true
    }
}

let args = CommandLine.arguments
_ = MainActor.assumeIsolated { runHoldQCLI(args) }
MainActor.assumeIsolated { joinLoginJob() }

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = App()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    #if TRACE
    // Test builds: --dark draws the app dark, for pictures of every window in both themes on a machine whose
    // system theme can't be switched over ssh.
    if args.contains("--dark") { app.appearance = NSAppearance(named: .darkAqua) }
    #endif
    app.run()
}
