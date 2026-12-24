// Whether the app under the hold is in the middle of something: a call, a recording, an export, a film, a download.
// Apps say so to macOS themselves: while such work runs they ask it not to put the Mac or the screen to sleep, and any
// process may read that list with no permission (it is what `pmset -g assertions` and Activity Monitor's «Preventing
// Sleep» show). Nothing about the app's documents or windows is read.
//
// What it can't see: work an app does without asking to keep the Mac awake, and work handed to a helper process, whose
// request stands under the helper's own number. Then the sign's line is the usual one.

import Foundation
#if canImport(IOKit)
import IOKit.pwr_mgt
#endif

// The values of kIOPMAssertPreventUserIdleSystemSleep, kIOPMAssertPreventUserIdleDisplaySleep,
// kIOPMAssertionTypePreventSystemSleep and the two older names of the first pair (IOPMLib.h). The disk's own request
// (PreventDiskIdle) says nothing a person would call work.
private let awake: Set<String> = ["PreventUserIdleSystemSleep", "PreventUserIdleDisplaySleep", "PreventSystemSleep",
                                  "NoIdleSleepAssertion", "NoDisplaySleepAssertion"]

func isBusy(_ pid: Int32, in all: [NSNumber: [[String: Any]]]) -> Bool {
    (all[NSNumber(value: pid)] ?? []).contains {
        awake.contains($0["AssertType"] as? String ?? "") && ($0["AssertLevel"] as? NSNumber)?.intValue ?? 0 != 0
    }
}

#if canImport(IOKit)
// The answer comes from another process (powerd). It is asked off the main thread and waited for 30 ms at most: the ring
// already counts from the press, and a sign that comes late is worse than one that says less.
func isBusy(_ pid: pid_t) -> Bool {
    final class Answer: @unchecked Sendable { var busy = false }   // written before the signal, read after it
    let answer = Answer(), done = DispatchSemaphore(value: 0)
    DispatchQueue.global(qos: .userInteractive).async {
        var list: Unmanaged<CFDictionary>?
        if IOPMCopyAssertionsByProcess(&list) == kIOReturnSuccess, let all = list?.takeRetainedValue() as? [NSNumber: [[String: Any]]] {
            answer.busy = isBusy(pid, in: all)
        }
        done.signal()
    }
    return done.wait(timeout: .now() + .milliseconds(30)) == .success && answer.busy
}
#endif
