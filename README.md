<picture><source media="(prefers-color-scheme: dark)" srcset="docs/icon-github-dark.png"><img src="docs/icon-github.png" width="128" alt="HoldQ icon"></picture>

# HoldQ CLI

Quit protection for Mac without a window, set from the command line by a person or an agent: ⌘Q quits only when held for a second.

Apple silicon.

## Install

```sh
brew install geragarazagh/tap/holdq-cli
holdq-cli start
holdq-cli login on
```

Or download [`HoldQ.dmg`](https://github.com/geragarazagh/holdq-cli/releases/latest/download/HoldQ.dmg); the command is then `/Applications/HoldQ.app/Contents/MacOS/HoldQ`.

## Commands

```text
Usage: holdq-cli status [--json]      prints version, running state, whether ⌘Q is held back now, hold
                                     duration, mapped ⌘Q keycode and Open at Login
       holdq-cli login on|off         turns Open at Login on or off
       holdq-cli start | stop         starts HoldQ in the background / quits it
       holdq-cli update               checks for an update now and installs it silently
       holdq-cli --keycode            prints the virtual keycode for ⌘Q in the current layout
       holdq-cli --version | --help
```

The same app with its window: [HoldQ](https://github.com/geragarazagh/holdq).
