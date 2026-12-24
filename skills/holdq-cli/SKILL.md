---
name: holdq-cli
description: "Sets up and checks HoldQ's CLI edition (⌘Q quits only when held, no window) via holdq-cli: status, Open at Login, start, stop, silent update. Use when installing, inspecting or configuring holdq-cli, or when a HoldQ with no window must be set from a terminal."
license: MIT
compatibility: "Apple silicon Mac with HoldQ's CLI edition installed (brew install geragarazagh/tap/holdq-cli)."
---

# HoldQ (CLI edition)

HoldQ makes ⌘Q quit the frontmost app only when held for a second. The CLI edition has no window: every setting is a `holdq-cli` command, and updates install themselves silently. The system shows it as «HoldQ» with its icon (Login Items, Activity Monitor). The windowed HoldQ (`brew install geragarazagh/tap/holdq`) is the same app with a settings window; only one of the two is installed at a time.

## Locate the CLI

```sh
holdq-cli --help
```

If it is missing, install with `brew install geragarazagh/tap/holdq-cli`. If the windowed HoldQ is installed, `holdq-cli` may be its smaller command line (no `login`, `start`, `stop`, `update`): check `--help`.

## Set it up once

```sh
holdq-cli start          # runs in the background, nothing on screen
holdq-cli login on       # Open at Login; shows as «HoldQ» in System Settings > General > Login Items
holdq-cli status --json  # version, running, active, holdSeconds, quitKeyCode, openAtLogin
```

## Commands

- `holdq-cli status [--json]`: version, running state, `active` (macOS gave HoldQ the ⌘Q key; an app that takes ⌘Q for itself alone cannot be told). With a remote desktop or a virtual machine in front ⌘Q goes to it (`active: false`, `letGo: true`), hold duration (1.0 s, fixed), the ⌘Q key code, Open at Login.
- `holdq-cli login on|off`: Open at Login. Run `login on` again after `brew upgrade --greedy`, which moves the app. If macOS asks for approval, the user turns HoldQ on in System Settings > General > Login Items & Extensions.
- `holdq-cli start` / `holdq-cli stop`: start in the background / quit. `start` fails (exit 1) when HoldQ does not answer or macOS refused it ⌘Q.
- `holdq-cli update`: check for an update now (HoldQ must be running, else exit 1); a found one installs and HoldQ restarts by itself. It also checks daily on its own.
- `holdq-cli --keycode`: the key code ⌘Q is taken from in the current layout.
- `holdq-cli --version`, `--help`. Unknown flags exit 1.

## Customizing & rebuilding from source

Clone `https://github.com/geragarazagh/holdq-cli`, read `AGENTS.md`, edit `holdTime` in `main.swift`, run `./build` (Xcode Command Line Tools are enough for an ad-hoc build), `holdq-cli stop`, replace the app, `holdq-cli start`. The next silent update brings the stock 1.0 s back unless `SUEnableAutomaticChecks` and `SUAutomaticallyUpdate` are false in `build`.
