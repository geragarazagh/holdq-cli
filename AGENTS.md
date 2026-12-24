# AGENTS.md — HoldQ (CLI edition)

HoldQ with no window: `⌘Q` quits only when held 1.0 s, zero permissions, plain Swift + AppKit + Carbon `RegisterEventHotKey`; every setting is a `holdq-cli` command and Sparkle updates install silently. The windowed HoldQ is a separate repo (geragarazagh/holdq); this one is a copy of its source with the window cut out (main.swift's hot key and HUD are the same code). No Xcode project; `./build` compiles directly with `swiftc`.

## Architecture

- `main.swift` — `holdTime` (1.0 s), layout-aware `quitKeyCode()`, Carbon `RegisterEventHotKey`, the HUD ring (`HUD`, a Core Animation fill) with a 120 Hz timer watching ⌘ and the deadline, `NSRunningApplication.terminate()`. No window: a hot key failure goes to stderr.
- `cli.swift` — `holdq-cli` (`status [--json]`, answered by the running app over a `CFMessagePort`: `active` means ⌘Q is registered now; `login on|off`, `start`, `stop`, `update`, `--keycode`, `--version`, `--help`); Open at Login as a launchd job that runs the app with `KeepAlive {Crashed}` (restarted after a crash, not after a clean quit) and `joinLoginJob()`, which keeps the running copy the job's own (any other launch kickstarts the job and exits).
- `busy.swift` — whether the app under the hold keeps the Mac or the screen awake (`IOPMCopyAssertionsByProcess`, no permission): the sign then says it is busy.
- `remote.swift` — remote desktops and virtual machines, by bundle id: while one is in front ⌘Q is let go and reaches it. No setting.
- `updates.swift` — Sparkle 2.10.1 with a user driver that shows nothing: automatic download, installed at once through `updater(_:willInstallUpdateOnQuit:immediateInstallationBlock:)`; `holdq-cli update` asks the running app over a distributed notification (with an id; requests without one are ignored, replies carry it) and prints its replies.

## Build

- `./build` — ad-hoc signed `HoldQ.app` (`-target arm64-apple-macos13.0`, LSUIElement). Works with Command Line Tools alone (`iconutil` fallback); full Xcode for `Assets.car` (required when `SIGN_ID` is set). `VERSION=… FEED=… ./build` only for a local update test.
- Release: `~/.local/share/signing/release .` (Developer ID, notarised DMG, `appcast.xml` for `releases/latest/download/appcast.xml` of this repo).

## Invariants

- **One watched copy**: while Open at Login is on, the running HoldQ is the launchd job's (`XPC_SERVICE_NAME` = `<id>.login`); `start` kickstarts the job, `login on`/`off` quit the running copy cleanly before registering or unregistering (unregistering kills the job's copy by signal), `stop` is a clean quit that launchd does not undo.

- **Zero permissions**: Carbon `RegisterEventHotKey`, never a `CGEventTap`, nor `CGEventSource.keyState`, which needs Input Monitoring.
- **No window, ever**: no NSWindow/NSAlert code; with no command it just runs in the background; unknown `--flags` exit 1.
- **Same bundle id as the windowed HoldQ** (`com.geragaraza.holdq`): the two are alternatives (cask `conflicts_with`), never installed together.
- **Settings never written for Sparkle**: automatic updates come from Info.plist only, so the windowed edition, sharing the defaults domain, stays asking.
- **Not in /Applications**: installed where Spotlight does not index apps (Homebrew's Caskroom, `~/.local`), shown in Login Items by its name and icon.
