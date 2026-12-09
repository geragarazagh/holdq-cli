<picture><source media="(prefers-color-scheme: dark)" srcset="docs/icon-github-dark.png"><img src="docs/icon-github.png" width="128" alt="HoldQ icon"></picture>

# HoldQ CLI

HoldQ without its window: quit protection for Mac, set from the command line by a person or an AI agent. ⌘Q quits an app only when held for a second.

Apple silicon.

## Install

```sh
brew install geragarazagh/tap/holdq-cli
holdq-cli start
holdq-cli login on
```

Or download [`HoldQ.dmg`](https://github.com/geragarazagh/holdq-cli/releases/latest/download/HoldQ.dmg).

## Commands

```text
Usage: holdq-cli status [--json]      prints version, running state, hold duration and mapped ⌘Q keycode
       holdq-cli login on|off         turns Open at Login on or off
       holdq-cli start | stop         starts HoldQ in the background / quits it
       holdq-cli update               checks for an update now and installs it silently
       holdq-cli --keycode            prints the virtual keycode for ⌘Q in the current layout
       holdq-cli --version | --help
```

The same app with its window: [HoldQ](https://github.com/geragarazagh/holdq).
