# REVIEW-1222: holdq-cli

Review of main of 2026-12-22, part 10 (unwindow, unwindow-cli, holdq, holdq-cli). **Stopped by the owner on 2026-12-22, unfinished.** Nothing in the code is changed on this branch.

## State

- Read: every shipped Swift file, the build script, README, AGENTS.md and the skill, by the main reader and by eight separate passes (files, concurrency, odd input, security, resources, macOS versions and displays, accessibility, update and install).
- Found: 9 suspected faults below, worst first. 35 in all four repos together.
- **Not done:** the second reading that tries to refute each fault, all fixes, all tests, the review of the diff. So every line below is a suspicion with its evidence, not a confirmed fault.
- Not built, not run: no Mac here, and no Swift code was compiled. Nothing is fixed.
- When this part is taken up again: refute each item first, then fix, one commit per fault. Code shared by a windowed app and its CLI edition gets the same fix in both.

## Found, not fixed (stopped before the fixes)

### 1. With VoiceOver on, a tapped ⌘Q does nothing and nothing says why

- Where: holdq/main.swift:137, 197-201; holdq-cli/main.swift:136, 196-200
- Trigger: VoiceOver on, another app in front, tap ⌘Q.
- What the user sees: The app does not quit and the line on the sign is not heard, so ⌘Q seems broken.
- Smallest fix: Speak the line another way when HoldQ is not the active app (for example AVSpeechSynthesizer with the assistive settings).
- How sure: Rests on an Apple list answer of 2017 and a Hammerspoon2 report that VoiceOver ignores announcements from background apps; not heard on a Mac.
- Also in: holdq

### 2. login on / login off quits the app and leaves it stopped when macOS refuses the change

- Where: holdq-cli/cli.swift:211-240; unwindow-cli/cli.swift:260-291
- Trigger: (a) `start`, then `login off` where it was never on: the status is then .notFound, not .notRegistered. (b) `login on` while running, and register() throws or ends in .requiresApproval.
- What the user sees: An error about Open at Login, exit 1, and the app is no longer running; nothing says so. ⌘Q quits at once again, or the shortcut is dead.
- Smallest fix: For off, act only on .enabled or .requiresApproval. Before each failure exit after the quit, open the app again if it was running.
- How sure: High for "a failure leaves it stopped" (code). The .notFound status and the throw rest on Apple documentation and a forum answer.
- Also in: unwindow-cli

### 3. Approving Open at Login in System Settings while the app runs makes the two-copy overlap the code avoids elsewhere

- Where: holdq-cli/cli.swift:83-87; unwindow-cli/cli.swift:100-104
- Trigger: The login item is off in Settings, `start` runs an unwatched copy, then the person turns the item on.
- What the user sees: By the repo's own measurement the job copy then gets no Apple events: `login off` fails after 10 s, and a silent update downloads but cannot install.
- Smallest fix: In the job branch, if there were other copies: quit them, wait, then hand over with KickstartAfterExit and exit.
- How sure: Medium-high; that the switch in Settings starts the job at once was not measured.
- Also in: unwindow-cli

### 4. Two update commands at once: the first waits 3 minutes and exits 1

- Where: updates.swift:58-71
- Trigger: A second `update` (or an agent's retry) while the first still runs.
- What the user sees: "No answer … in 3 minutes.", exit 1, although the check or the update succeeded.
- Smallest fix: Refuse the new id alone while an asked check is running, or keep a list of ids.
- How sure: High: code of both sides.
- Also in: unwindow-cli

### 5. A version skipped in the windowed app stops the silent updates of the CLI edition

- Where: updates.swift:30-41
- Trigger: Skip This Version in the windowed app, later change to the CLI edition (same settings, own lower numbers).
- What the user sees: Daily updates stop until a higher version; nothing says so.
- Smallest fix: Remove Sparkle's three SUSkipped… keys before the updater starts.
- How sure: High: Sparkle 2.10.1 source. Few people will meet it.
- Also in: unwindow-cli

### 6. After the app is moved, start hands over to a job that points at the old place

- Where: holdq-cli/cli.swift:82-91, 244; unwindow-cli/cli.swift:100-108, 295
- Trigger: Open at Login on, then `brew upgrade --greedy` or a manual move.
- What the user sees: "did not start", exit 1; only the SKILL files say to run `login on` again.
- Smallest fix: Check that the job runs after the kickstart, else open the bundle unwatched or say what to do.
- How sure: Medium: developer reports, not measured.
- Also in: unwindow-cli

### 7. The sign can come up on the wrong display

- Where: holdq/main.swift:150; holdq-cli/main.swift:149
- Trigger: Two displays with "Displays have separate Spaces" off, or a full-screen app on the second display, then ⌘Q.
- What the user sees: The sign is on the primary display, so ⌘Q seems to do nothing.
- Smallest fix: Take the screen of the front app's window, NSScreen.main as the fallback.
- How sure: Medium: a note in alt-tab-macos contradicts Apple's page. One look with two displays settles it.
- Also in: holdq

### 8. Cancelling the administrator prompt during update gives three silent minutes

- Where: updates.swift:134
- Trigger: The app is in a folder this user cannot write to; Cancel at the password prompt.
- What the user sees: "No answer … in 3 minutes.", exit 1.
- Smallest fix: Reply "error" from dismissUpdateInstallation when a reply is still owed.
- How sure: High: Sparkle source.
- Also in: unwindow-cli

### 9. The comment on update safety says more than Sparkle checks

- Where: updates.swift, header lines on the Developer ID signature
- Trigger: None for users today.
- What the user sees: Sparkle 2.10.1 compares the Developer ID team only when the EdDSA check fails, so the EdDSA key is the one secret that matters.
- Smallest fix: Correct the sentence.
- How sure: Certain: Sparkle/SUUpdateValidator.m:66-95, 172-227.
- Also in: unwindow, unwindow-cli, holdq

## Weaker suspicions

- `login on` when it is already on may fail with "already registered".
- An asked download longer than 3 minutes ends in "No answer".
- VERSION and FEED left in the shell also go into a signed build.

## Suspected and refuted while reading

- A late, lost or doubled release, a layout change or an app switch in a hold: nothing quits.
- CFMessagePort reply ownership: correct.
- Distributed notifications as an attack: only a check for a signed update.

## Not read

- The drawing code in icon.swift was only skimmed; it does not ship.
- Web pages that the fetch limit stopped, for example the pull requests on Split View detection and Thaw issue 1930.
