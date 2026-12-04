import Foundation
import Testing
@testable import VoiceCore

// Double taps on R, B, X and Select (Taps.swift).

/// A tap of `length` seconds pressed at `at`: what its press and its release return, and its release time.
private func tap(_ run: inout TapRun, at: Double, length: Double = 0.1) -> (press: Tap?, release: Tap?, end: Double) {
    let press = run.press(at: at)
    return (press, run.release(at: at + length), at + length)
}

@Test func theWindowIsFourTenths() {
    #expect(doubleTapWindow == 0.4)
}

@Test func aSecondPress035AfterIsADoubleTapAnd045TwoSingles() {
    // specs/chat-tune-ups.md D4: 0.4 s since 2026-11-21 (0.3 before).
    var run = TapRun(hold: minimumHold(.b))
    let first = tap(&run, at: 10)
    #expect(tap(&run, at: first.end + 0.35).release == .double)
    let third = tap(&run, at: 20)
    #expect(third.release == .first)
    let fourth = tap(&run, at: third.end + 0.45)
    #expect(fourth.press == .single && fourth.release == .first)
    #expect(run.windowEnded(after: fourth.end) == .single)
}

@Test func oneTapIsSingleOnceTheWindowPasses() {
    var run = TapRun(hold: minimumHold(.x))
    let one = tap(&run, at: 10)
    #expect(one.press == nil && one.release == .first)
    #expect(run.windowEnded(after: one.end) == .single)
    #expect(run.windowEnded(after: one.end) == nil)   // once
}

@Test func theMeasuredGapsInsideADoubleTapMakeOne() {
    // 69 to 240 ms from the first release to the second press (B and R, 2026-11-13).
    for gap in [0.069, 0.12, 0.24, 0.29] {
        var run = TapRun(hold: minimumHold(.b))
        let first = tap(&run, at: 0)
        #expect(first.release == .first)
        let second = tap(&run, at: first.end + gap)
        #expect(second.press == nil && second.release == .double)
        #expect(run.windowEnded(after: first.end) == nil)    // an older release
        #expect(run.windowEnded(after: second.end) == nil)   // a double tap has no single
    }
}

@Test func theMeasuredGapsBetweenSeparateTapsMakeTwoSingles() {
    // 640 ms and more between separate taps.
    for gap in [0.64, 0.9, 2.0] {
        var run = TapRun(hold: minimumHold(.select))
        let first = tap(&run, at: 0)
        #expect(first.release == .first)
        #expect(run.windowEnded(after: first.end) == .single)
        let second = tap(&run, at: first.end + gap)
        #expect(second.press == nil && second.release == .first)
        #expect(run.windowEnded(after: second.end) == .single)
    }
}

@Test func aLatePressEndsTheRunBeforeItsTimerDoes() {
    // The window's timer can run after the next press: the press ends the run, with its single tap.
    var run = TapRun(hold: minimumHold(.x))
    let first = tap(&run, at: 0)
    let second = tap(&run, at: first.end + 0.41)
    #expect(second.press == .single && second.release == .first)
    #expect(run.windowEnded(after: first.end) == nil)    // the first run's timer, late
    #expect(run.windowEnded(after: second.end) == .single)
}

@Test func aThirdTapDoesNothingMore() {
    var run = TapRun(hold: minimumHold(.r))
    #expect(tap(&run, at: 0).release == .first)
    #expect(tap(&run, at: 0.2).release == .double)
    #expect(tap(&run, at: 0.4).release == nil)
    let fourth = tap(&run, at: 0.6)
    #expect(fourth.press == nil && fourth.release == nil)
    #expect(run.windowEnded(after: fourth.end) == nil)
    // The run is over: the next tap starts a new one.
    #expect(tap(&run, at: 2).release == .first)
}

@Test func aSecondPressHeldIsAHoldAndDropsTheFirstTap() {
    var run = TapRun(hold: minimumHold(.b))
    let first = tap(&run, at: 0)
    #expect(run.press(at: 0.25) == nil)
    #expect(run.windowEnded(after: first.end) == nil)   // the button is down
    #expect(run.release(at: 0.25 + minimumHold(.b)) == nil)
    #expect(run.windowEnded(after: 0.25 + minimumHold(.b)) == nil)
    #expect(tap(&run, at: 1).release == .first)
}

@Test func aHoldIsNoTap() {
    var run = TapRun(hold: minimumHold(.x))
    let held = tap(&run, at: 0, length: 0.5)
    #expect(held.release == nil)
    #expect(run.windowEnded(after: held.end) == nil)
    #expect(tap(&run, at: 5, length: 0.49).release == .first)   // any press released before the hold time
}

@Test func aReleaseWithNoPressIsIgnored() {
    var run = TapRun(hold: minimumHold(.select))
    #expect(run.release(at: 1) == nil)
    #expect(run.windowEnded(after: 1) == nil)
}

// The run's times for listener.log (TapTiming): a single tap's hold, a double tap's two holds and gap.

@Test func aSingleTapLogsItsHold() {
    var run = TapRun(hold: minimumHold(.b))
    let one = tap(&run, at: 10, length: 0.137)
    #expect(one.release == .first)
    #expect(run.timing.logFields == ["held_s": 0.137])
    #expect(run.windowEnded(after: one.end) == .single)
    #expect(run.timing.logFields == ["held_s": 0.137])
    #expect(run.timing.holds.count == 1 && run.timing.gap == nil)
}

@Test func aDoubleTapLogsBothHoldsAndTheGap() {
    var run = TapRun(hold: minimumHold(.b))
    let first = tap(&run, at: 0, length: 0.11)
    let second = tap(&run, at: first.end + 0.152, length: 0.17)
    #expect(second.release == .double)
    #expect(run.timing.logFields == ["held_s": 0.17, "first_held_s": 0.11, "gap_s": 0.152])
    // Chatter shows as holds and a gap of a few milliseconds, two presses as tenths.
    var chatter = TapRun(hold: minimumHold(.b))
    let bounce = tap(&chatter, at: 5, length: 0.004)
    #expect(tap(&chatter, at: bounce.end + 0.006, length: 0.003).release == .double)
    #expect(chatter.timing.logFields == ["held_s": 0.003, "first_held_s": 0.004, "gap_s": 0.006])
}

@Test func aRunEndedByALatePressLogsItsOwnTap() {
    // The press that ends a run starts the next: the single tap it returns has the old run's hold.
    var run = TapRun(hold: minimumHold(.x))
    let first = tap(&run, at: 0, length: 0.12)
    #expect(run.press(at: first.end + 0.5) == .single)
    #expect(run.timing.logFields == ["held_s": 0.12])
    #expect(run.release(at: first.end + 0.5 + 0.2) == .first)
    #expect(run.timing.logFields == ["held_s": 0.2])
}

@Test func aHoldLeavesNoTimesInTheNextRun() {
    var run = TapRun(hold: minimumHold(.b))
    let first = tap(&run, at: 0, length: 0.1)
    _ = tap(&run, at: first.end + 0.1, length: minimumHold(.b))   // the second press is a hold
    #expect(tap(&run, at: 2, length: 0.15).release == .first)
    #expect(run.timing.logFields == ["held_s": 0.15])
    #expect(TapTiming().logFields.isEmpty)   // a remote gesture's: no times here
}

// A and Y's double taps, from their short takes (TakeTapRun). Each A or Y press starts a take, and
// the listener handles the release only once va-record has started: a Y tap's release is handled
// 0.21 to 0.48 s after its press (listener.log, release_ms), and a second press made meanwhile right
// after it. A's press starts its take the same way.

/// A short A or Y take pressed at `at` whose release the listener handled `handled` later.
private func shortTake(_ run: inout TakeTapRun, at: Double, handled: Double = 0.24) -> (double: Bool, end: Double) {
    (run.tap(pressedAt: at, releasedAt: at + handled), at + handled)
}

@Test func aDoubleTapOnAIsTheStatusAndOnYItsQuestion() {
    // Since 2026-11-13, 12:38: the status moved from Y's double tap to A's.
    #expect(takeDoubleTap(.a) == .status)
    #expect(takeDoubleTap(.y) == .quickReply)
    // Start's taps begin and end a take; the other buttons count theirs with TapRun.
    for button in [Button.start, .b, .x, .r, .l, .select] { #expect(takeDoubleTap(button) == nil) }
}

@Test func twoShortTakesInsideTheWindowAreTheDoubleTap() {
    // From the release's handling to the next press's: as little as va-record's stop (12 to 30 ms),
    // or a press made later, up to the window. A and Y count the same way.
    for gap in [0.012, 0.03, 0.069, 0.24, 0.29] {
        var run = TakeTapRun()
        let first = shortTake(&run, at: 10)
        #expect(!first.double)
        #expect(shortTake(&run, at: first.end + gap, handled: 0.48).double, "\(gap)")
    }
}

@Test func shortTakesFurtherApartAreNoDoubleTap() {
    for gap in [0.41, 0.64, 2.0] {
        var run = TakeTapRun()
        let first = shortTake(&run, at: 0)
        let second = shortTake(&run, at: first.end + gap)
        #expect(!second.double, "\(gap)")
        // The second starts a new run: a third close behind it is the double tap.
        #expect(shortTake(&run, at: second.end + 0.1).double)
    }
}

@Test func aAndYEachCountInTheirOwnRun() {
    // With one run per button, as the listener keeps them (Controller.swift's takeTaps), an A tap then
    // a Y tap is no double tap of either. This checks the runs, not the listener's wiring.
    var runs: [Button: TakeTapRun] = [:]
    func take(_ button: Button, at: Double) -> Bool {
        runs[button, default: TakeTapRun()].tap(pressedAt: at, releasedAt: at + 0.24)
    }
    #expect(!take(.a, at: 0))
    #expect(!take(.y, at: 0.3))
    #expect(!take(.a, at: 2))
    #expect(take(.a, at: 2.3))
    #expect(!take(.y, at: 2.6))
}

@Test func aThirdShortTakeDoesNothingMore() {
    var run = TakeTapRun()
    #expect(!shortTake(&run, at: 0).double)
    #expect(shortTake(&run, at: 0.3).double)
    #expect(!shortTake(&run, at: 0.6).double)
    #expect(!shortTake(&run, at: 0.9).double)
    // After the window, a new run.
    #expect(!shortTake(&run, at: 3).double)
    #expect(shortTake(&run, at: 3.3).double)
}

@Test func aShortTakeDoubleTapLogsBothHoldsAndTheGap() {
    var run = TakeTapRun()
    let first = shortTake(&run, at: 10, handled: 0.24)
    #expect(shortTake(&run, at: first.end + 0.05, handled: 0.48).double)
    #expect(run.timing.logFields == ["held_s": 0.48, "first_held_s": 0.24, "gap_s": 0.05])
    // After a take that counted, the next double tap's times are its own.
    run.end()
    let again = shortTake(&run, at: 20, handled: 0.3)
    #expect(shortTake(&run, at: again.end + 0.1, handled: 0.21).double)
    #expect(run.timing.logFields == ["held_s": 0.21, "first_held_s": 0.3, "gap_s": 0.1])
}

@Test func aTakeThatCountsOrFailsEndsTheRun() {
    // A hold (a take that counts) or a failed take after a tap: the next tap starts a new run.
    var run = TakeTapRun()
    let first = shortTake(&run, at: 0)
    run.end()
    let second = shortTake(&run, at: first.end + 0.1)
    #expect(!second.double)
    #expect(shortTake(&run, at: second.end + 0.1).double)
}

// A's drafts in parts mode (DraftGesture, specs/multi-segment-prompts.md, decision 28): every hold
// is a part, kept and not sent; a lone tap with parts kept sends them once the window passes; a tap
// with none does nothing; two taps are still the status.

/// An A take on `gesture` pressed at `at` and released `length` later: what its press said and,
/// released short of minimumHold(.a), whether it was the double tap. A take that counts is recorded
/// as the listener records it (segmentRecorded).
private func aTake(_ gesture: inout DraftGesture, at: Double, length: Double)
    -> (take: ATake, double: Bool, end: Double) {
    let take = gesture.press(at: at)
    let end = at + length
    guard holdCounts(.a, seconds: length) else {
        return (take, gesture.tap(pressedAt: at, releasedAt: end), end)
    }
    if take == .plain { gesture.takeEnded() } else { gesture.segmentRecorded(take) }
    return (take, false, end)
}

@Test func holdToSendKeepsEveryHoldPlain() {
    // Decision 31: the original push to talk, no drafts, no send tap.
    var gesture = DraftGesture()
    let hold = gesture.press(at: 0, mode: .holdToSend)
    #expect(hold == .plain)
    gesture.takeEnded()
    #expect(!gesture.isOpen)
    let tap = gesture.press(at: 3, mode: .holdToSend)
    #expect(tap == .plain)
    #expect(gesture.tap(pressedAt: 3, releasedAt: 3.15) == false)
    #expect(gesture.windowEnded(after: 3.15) == false)
    // A's double tap is the status in either mode.
    _ = gesture.press(at: 3.25, mode: .holdToSend)
    #expect(gesture.tap(pressedAt: 3.25, releasedAt: 3.4) == true)
    #expect(!gesture.isOpen)
}

@Test func aDraftLeftOpenAcrossASwitchToHoldToSendStillSends() {
    // Parts kept in parts mode, then the switch: holds are plain, and a lone tap still sends the parts.
    var gesture = DraftGesture()
    #expect(gesture.press(at: 0, mode: .parts) == .opensDraft)
    gesture.segmentRecorded(.opensDraft)
    #expect(gesture.press(at: 5, mode: .holdToSend) == .plain)
    gesture.takeEnded()
    #expect(gesture.isOpen)
    _ = gesture.press(at: 10, mode: .holdToSend)
    #expect(gesture.tap(pressedAt: 10, releasedAt: 10.15) == false)
    #expect(gesture.windowEnded(after: 10.15) == true)
    #expect(!gesture.isOpen)
}

@Test func theAModeIsConfigLocalsLastLine() {
    #expect(aModeSetting("") == .parts)
    #expect(aModeSetting("VA_AGENT=copilot\n") == .parts)
    #expect(aModeSetting("VA_A_MODE=hold-to-send\n") == .holdToSend)
    #expect(aModeSetting("VA_A_MODE=\"hold-to-send\"") == .holdToSend)
    #expect(aModeSetting("VA_A_MODE='parts'") == .parts)
    #expect(aModeSetting("  VA_A_MODE=hold-to-send  ") == .holdToSend)
    // The last line wins, as when zsh sources the file; a comment or another name doesn't count.
    #expect(aModeSetting("VA_A_MODE=hold-to-send\nVA_A_MODE=parts\n") == .parts)
    #expect(aModeSetting("VA_A_MODE=hold-to-send\n# VA_A_MODE=parts\nXVA_A_MODE=parts\n") == .holdToSend)
    // A value that isn't a mode is parts, the default.
    #expect(aModeSetting("VA_A_MODE=hold\n") == .parts)
    #expect(AMode.holdToSend.rawValue == "hold-to-send")
    // As zsh reads them, so va-a-mode status agrees: a comment after the value, export before it.
    #expect(aModeSetting("VA_A_MODE=hold-to-send # note\n") == .holdToSend)
    #expect(aModeSetting("VA_A_MODE=hold-to-send;\n") == .holdToSend)
    #expect(aModeSetting("export VA_A_MODE=hold-to-send\n") == .holdToSend)
    #expect(aModeSetting("export  VA_A_MODE=\"hold-to-send\" # why\n") == .holdToSend)
    #expect(aModeSetting("VA_A_MODE='hold-to-send' # note\nexport VA_A_MODE=parts\n") == .parts)
    #expect(aModeSetting("exportVA_A_MODE=hold-to-send\n") == .parts)
}

// X's lone tap settled by an A press inside its window (decision 30; the review of 2026-11-17, 20:01).

@Test func anotherPressSettlesALoneTapAtOnce() {
    var run = TapRun(hold: minimumHold(.x))
    _ = run.press(at: 0)
    #expect(run.release(at: 0.1) == .first)
    #expect(run.settle() == .single)
    #expect(run.timing.logFields == ["held_s": 0.1])
    // The window's timer then finds nothing, and a later press starts a new run.
    #expect(run.windowEnded(after: 0.1) == nil)
    #expect(run.press(at: 0.2) == nil)
    #expect(run.release(at: 0.3) == .first)
}

@Test func settlingLeavesAHeldButtonADoubleTapOrNoRunAlone() {
    var none = TapRun(hold: minimumHold(.x))
    #expect(none.settle() == nil)
    // X down again inside the window: its second press is under way, so nothing is settled.
    var down = TapRun(hold: minimumHold(.x))
    _ = down.press(at: 0)
    _ = down.release(at: 0.1)
    _ = down.press(at: 0.2)
    #expect(down.settle() == nil)
    #expect(down.release(at: 0.3) == .double)
    // After the double tap, settling only ends the run: no single.
    #expect(down.settle() == nil)
    #expect(down.windowEnded(after: 0.3) == nil)
}

@Test func aLoneYTapEndsItsWindowOnlyWithNoPressSince() {
    // specs/parts-listen-between.md, decision 11: Y's single tap, the cancel of A's parts.
    var run = TakeTapRun()
    #expect(run.tap(pressedAt: 10, releasedAt: 10.1) == false)
    #expect(run.windowEnded(after: 10.1, down: false) == true)
    #expect(run.windowEnded(after: 10.1, down: false) == false)   // the run ended: once only
    // A second tap in the window is the double tap: its first tap's window finds nothing.
    var double = TakeTapRun()
    _ = double.tap(pressedAt: 10, releasedAt: 10.1)
    #expect(double.tap(pressedAt: 10.3, releasedAt: 10.35) == true)
    #expect(double.windowEnded(after: 10.1, down: false) == false)
    #expect(double.windowEnded(after: 10.35, down: false) == false)
    // Y down again when the window ends: not yet a single tap; its press decides.
    var held = TakeTapRun()
    _ = held.tap(pressedAt: 10, releasedAt: 10.1)
    #expect(held.windowEnded(after: 10.1, down: true) == false)
    #expect(held.tap(pressedAt: 10.3, releasedAt: 10.45) == true)   // released short: the double tap
    // A take that counted ends the run.
    var take = TakeTapRun()
    _ = take.tap(pressedAt: 10, releasedAt: 10.1)
    take.end()
    #expect(take.windowEnded(after: 10.1, down: false) == false)
}

@Test func anAPressSettlesYsLoneTapInsideItsWindow() {
    // Decision 12: settled before the A press opens a fresh draft, so the window's timer then finds nothing.
    var run = TakeTapRun()
    _ = run.tap(pressedAt: 10, releasedAt: 10.1)
    #expect(run.settle(at: 10.25) == true)
    #expect(run.windowEnded(after: 10.1, down: false) == false)
    // After the window it is too late to settle (the timer has it), and with no run there is nothing.
    var late = TakeTapRun()
    _ = late.tap(pressedAt: 10, releasedAt: 10.1)
    #expect(late.settle(at: 10.1 + doubleTapWindow + 0.01) == false)
    var none = TakeTapRun()
    #expect(none.settle(at: 10) == false)
    // A double tap isn't settled.
    var double = TakeTapRun()
    _ = double.tap(pressedAt: 10, releasedAt: 10.1)
    _ = double.tap(pressedAt: 10.2, releasedAt: 10.25)
    #expect(double.settle(at: 10.3) == false)
}

@Test func aHoldOpensADraftAndIsKeptNotSent() {
    var gesture = DraftGesture()
    let hold = aTake(&gesture, at: 10, length: 2)
    #expect(hold.take == .opensDraft)
    #expect(gesture.isOpen)
    #expect(gesture.number == 1)
    // Its release sends nothing: no window ends in a send.
    #expect(gesture.windowEnded(after: hold.end) == false)
    #expect(gesture.isOpen)
    // A hold right after a tap opens one the same way: there is no tap then hold any more.
    var other = DraftGesture()
    let tap = aTake(&other, at: 0, length: 0.15)
    #expect(aTake(&other, at: tap.end + 0.1, length: 2).take == .opensDraft)
    #expect(other.isOpen)
}

@Test func aTapWithNothingKeptDoesNothing() {
    // A wake tap, or any lone tap before the first part: no send, ever.
    var gesture = DraftGesture()
    let tap = aTake(&gesture, at: 0, length: 0.15)
    #expect(tap.take == .opensDraft && !tap.double)
    #expect(gesture.windowEnded(after: tap.end) == false)
    #expect(gesture.overdue(at: tap.end + 5) == false)
    #expect(!gesture.isOpen)
    // The next hold opens the draft.
    #expect(aTake(&gesture, at: tap.end + 2, length: 2).take == .opensDraft)
}

/// A gesture with a draft open, its first part ended at the returned time.
private func openDraft(at: Double = 0) -> (gesture: DraftGesture, end: Double) {
    var gesture = DraftGesture()
    let hold = aTake(&gesture, at: at, length: 3)
    return (gesture, hold.end)
}

@Test func withADraftOpenEachHoldIsAPart() {
    var (gesture, end) = openDraft()
    // Any pause: the microphone is off between parts.
    for pause in [0.1, 0.5, 10.0, 600.0] {
        let hold = aTake(&gesture, at: end + pause, length: 1.5)
        #expect(hold.take == .segment)
        #expect(gesture.windowEnded(after: hold.end) == false)
        end = hold.end
    }
    #expect(gesture.isOpen)
}

@Test func aLoneTapWithPartsKeptSendsOnceTheWindowPasses() {
    var (gesture, end) = openDraft()
    let tap = aTake(&gesture, at: end + 5, length: 0.15)
    #expect(tap.take == .segment && !tap.double)   // pressed as a part, released as a tap
    #expect(gesture.isOpen)
    #expect(gesture.windowEnded(after: tap.end) == true)
    #expect(!gesture.isOpen)
    #expect(gesture.windowEnded(after: tap.end) == false)   // once
    // The next hold opens a new draft.
    let next = aTake(&gesture, at: tap.end + 2, length: 2)
    #expect(next.take == .opensDraft)
    #expect(gesture.number == 2)
}

@Test func aDoubleTapWithPartsKeptIsTheStatusAndLeavesThemKept() {
    var (gesture, end) = openDraft()
    let first = aTake(&gesture, at: end + 2, length: 0.15)
    let second = aTake(&gesture, at: first.end + 0.1, length: 0.2)
    #expect(second.double)
    #expect(gesture.windowEnded(after: first.end) == false)    // the second press cancelled the send
    #expect(gesture.windowEnded(after: second.end) == false)   // a double tap sends nothing
    #expect(gesture.isOpen)
    // A third tap does nothing, as today.
    let third = aTake(&gesture, at: second.end + 0.1, length: 0.15)
    #expect(!third.double)
    #expect(gesture.windowEnded(after: third.end) == false)
    // Later, a lone tap sends.
    let send = aTake(&gesture, at: third.end + 3, length: 0.15)
    #expect(gesture.windowEnded(after: send.end) == true)
}

@Test func aDoubleTapWithNothingKeptIsStillTheStatus() {
    var gesture = DraftGesture()
    let first = aTake(&gesture, at: 0, length: 0.15)
    let second = aTake(&gesture, at: first.end + 0.1, length: 0.15)
    #expect(second.double)
    #expect(gesture.windowEnded(after: second.end) == false)
    #expect(!gesture.isOpen)
}

@Test func aTapThenAHoldWithPartsKeptIsOneMorePart() {
    var (gesture, end) = openDraft()
    let tap = aTake(&gesture, at: end + 2, length: 0.15)
    let hold = aTake(&gesture, at: tap.end + 0.2, length: 2)
    #expect(hold.take == .segment)
    #expect(gesture.windowEnded(after: tap.end) == false)   // the hold's press cancelled the send
    #expect(gesture.isOpen)
}

@Test func aPressAfterTheWindowWhoseTimerHasNotRunSendsFirst() {
    var (gesture, end) = openDraft()
    let tap = aTake(&gesture, at: end + 2, length: 0.15)
    #expect(gesture.overdue(at: tap.end + 0.2) == false)    // inside the window: not yet
    #expect(gesture.overdue(at: tap.end + 0.45) == true)
    #expect(!gesture.isOpen)
    #expect(gesture.windowEnded(after: tap.end) == false)   // the timer then finds it sent
}

@Test func aDraftWhosePartsAllCameBackEmptyCloses() {
    // The only part was silent: nothing is kept, so a tap does nothing and the next hold opens anew.
    var (gesture, end) = openDraft()
    gesture.segmentEmpty(draft: gesture.number)
    #expect(!gesture.isOpen)
    let tap = aTake(&gesture, at: end + 2, length: 0.15)
    #expect(gesture.windowEnded(after: tap.end) == false)
    #expect(aTake(&gesture, at: tap.end + 2, length: 1).take == .opensDraft)
    // An empty report that comes after the send tap, inside its window, cancels the send.
    var (other, otherEnd) = openDraft()
    let send = aTake(&other, at: otherEnd + 1, length: 0.15)
    other.segmentEmpty(draft: other.number)
    #expect(other.windowEnded(after: send.end) == false)
    // One part kept after an empty one: the send has something.
    var (third, thirdEnd) = openDraft()
    third.segmentEmpty(draft: third.number)
    let hold = aTake(&third, at: thirdEnd + 1, length: 1)
    #expect(hold.take == .opensDraft)
    let tapped = aTake(&third, at: hold.end + 1, length: 0.15)
    #expect(third.windowEnded(after: tapped.end) == true)
}

@Test func anEmptyPartLeavesTheOthersKept() {
    var (gesture, end) = openDraft()
    let second = aTake(&gesture, at: end + 1, length: 1)
    gesture.segmentEmpty(draft: gesture.number)   // the second came back empty
    #expect(gesture.isOpen)
    let tap = aTake(&gesture, at: second.end + 1, length: 0.15)
    #expect(gesture.windowEnded(after: tap.end) == true)
}

@Test func anEmptyReportDuringTheNextPartKeepsThatPart() {
    // The first part comes back empty while the second records: the second still counts.
    var (gesture, end) = openDraft()
    #expect(gesture.press(at: end + 0.5) == .segment)
    gesture.segmentEmpty(draft: gesture.number)
    gesture.segmentRecorded(.segment)
    #expect(gesture.isOpen)
    let tap = aTake(&gesture, at: end + 3, length: 0.15)
    #expect(gesture.windowEnded(after: tap.end) == true)
}

@Test func aRefusedSendReopensTheDraft() {
    var (gesture, end) = openDraft()
    let tap = aTake(&gesture, at: end + 2, length: 0.15)
    #expect(gesture.windowEnded(after: tap.end) == true)
    gesture.reopen()   // a waiting dialog in the anchor tab
    #expect(gesture.isOpen)
    // The next hold is a part of the same draft, and a later tap sends it.
    #expect(aTake(&gesture, at: tap.end + 5, length: 1).take == .segment)
    let again = aTake(&gesture, at: tap.end + 9, length: 0.15)
    #expect(gesture.windowEnded(after: again.end) == true)
}

@Test func aLateEmptyPartOfADroppedDraftLeavesTheNextOneAlone() {
    var (gesture, end) = openDraft()
    let dropped = gesture.number
    #expect(gesture.press(at: end + 1) == .segment)
    gesture.dropped()   // X while the second part records; the first is still being transcribed
    // A new draft opens before the first draft's part comes back empty.
    let hold = aTake(&gesture, at: end + 3, length: 1)
    #expect(hold.take == .opensDraft)
    #expect(gesture.number == dropped + 1)
    gesture.segmentEmpty(draft: dropped)
    #expect(gesture.isOpen)
    let send = aTake(&gesture, at: hold.end + 1, length: 0.15)
    #expect(gesture.windowEnded(after: send.end) == true)
}

@Test func aDraftWhoseAnchorIsGoneAtAPartCloses() {
    // Several parts kept, then a part finds the anchor tab closed: the draft closes at once, so a tap
    // sends nothing and the next hold opens a new draft (Curtis, 2026-11-29).
    var (gesture, end) = openDraft()
    let second = aTake(&gesture, at: end + 1, length: 1)
    #expect(second.take == .segment)
    gesture.anchorGone(draft: gesture.number)
    #expect(!gesture.isOpen)
    let tap = aTake(&gesture, at: second.end + 2, length: 0.15)
    #expect(gesture.windowEnded(after: tap.end) == false)
    let next = aTake(&gesture, at: tap.end + 2, length: 1)
    #expect(next.take == .opensDraft)
}

@Test func aClosedAnchorsDraftCountsNoneOfItsParts() {
    // The close forgets the parts it counted: were a part pressed for the closed draft still counted
    // (segmentRecorded(.segment); the listener drops it instead, ClosedTabWindow), the draft would hold
    // only that part, so its one empty report closes it again rather than leaving it open on the old
    // parts' count.
    var (gesture, end) = openDraft()
    #expect(aTake(&gesture, at: end + 1, length: 1).take == .segment)   // two parts counted
    gesture.anchorGone(draft: gesture.number)
    gesture.segmentRecorded(.segment)
    #expect(gesture.isOpen)
    gesture.segmentEmpty(draft: gesture.number)
    #expect(!gesture.isOpen)
}

@Test func anAnchorGoneReportCancelsAPendingSendAndSparesANewerDraft() {
    // The report comes after the send tap, inside its window: the send is cancelled.
    var (gesture, end) = openDraft()
    let send = aTake(&gesture, at: end + 1, length: 0.15)
    gesture.anchorGone(draft: gesture.number)
    #expect(gesture.windowEnded(after: send.end) == false)
    // A report for an older draft (sent since, and a new one opened) leaves the new one open.
    var (other, otherEnd) = openDraft()
    let old = other.number
    let tapped = aTake(&other, at: otherEnd + 1, length: 0.15)
    #expect(other.windowEnded(after: tapped.end) == true)
    #expect(aTake(&other, at: tapped.end + 2, length: 1).take == .opensDraft)
    other.anchorGone(draft: old)
    #expect(other.isOpen)
}

@Test func xDuringAPartDropsTheDraft() {
    var (gesture, end) = openDraft()
    #expect(gesture.press(at: end + 2) == .segment)   // X pressed while it records
    #expect(xDropsDraft(recording: .a, draftOpen: gesture.isOpen, take: .segment))
    gesture.dropped()
    #expect(!gesture.isOpen)
    // A tap then does nothing, and the next hold opens a new draft.
    let tap = aTake(&gesture, at: end + 4, length: 0.15)
    #expect(gesture.windowEnded(after: tap.end) == false)
    #expect(aTake(&gesture, at: end + 6, length: 2).take == .opensDraft)
}

// The phone's Mac mode feeds the same draft (decision 20): its parts, send and drop arrive as lines.

@Test func aRemoteSegmentOpensADraftOrAddsToIt() {
    var gesture = DraftGesture()
    #expect(gesture.remoteSegment() == .opensDraft)
    #expect(gesture.isOpen)
    let number = gesture.number
    #expect(gesture.remoteSegment() == .segment)
    #expect(gesture.number == number)
    // A desk hold then adds to the phone's draft, and a desk tap sends it.
    #expect(gesture.press(at: 10) == .segment)
    gesture.segmentRecorded(.segment)
    let tap = aTake(&gesture, at: 12, length: 0.15)
    #expect(gesture.windowEnded(after: tap.end) == true)
    #expect(!gesture.isOpen)
}

@Test func aRemoteSendSendsAnOpenDraftOnly() {
    var gesture = DraftGesture()
    #expect(gesture.sendNow() == false)   // nothing kept: the nothing cue
    _ = gesture.remoteSegment()
    #expect(gesture.sendNow() == true)
    #expect(!gesture.isOpen)
    #expect(gesture.sendNow() == false)
    // Refused on the Mac: open again for a later send, from either input.
    gesture.reopen()
    #expect(gesture.sendNow() == true)
}

@Test func aRemoteSendCancelsADeskTapsPendingSend() {
    var (gesture, end) = openDraft()
    let tap = aTake(&gesture, at: end + 2, length: 0.15)
    #expect(gesture.sendNow() == true)
    #expect(gesture.windowEnded(after: tap.end) == false)   // sent once, not twice
}

@Test func aRemoteSegmentOfAnEmptyDraftClosesIt() {
    var gesture = DraftGesture()
    _ = gesture.remoteSegment()
    gesture.segmentEmpty(draft: gesture.number)
    #expect(!gesture.isOpen)
    #expect(gesture.remoteSegment() == .opensDraft)
}

@Test func aControllerResetKeepsTheDraftButNotItsPendingSend() {
    var (gesture, end) = openDraft()
    let tap = aTake(&gesture, at: end + 2, length: 0.15)
    gesture.reset()
    #expect(gesture.windowEnded(after: tap.end) == false)
    #expect(gesture.isOpen)
}

@Test func xDropsTheKeptPartsOnlyWhileAPartRecords() {
    #expect(xDropsDraft(recording: .a, draftOpen: true, take: .segment))
    // The first part recording, with nothing kept yet: only that part goes.
    #expect(!xDropsDraft(recording: .a, draftOpen: false, take: .opensDraft))
    // A plain take (hold-to-send) with parts left over from parts mode: only the take goes.
    #expect(!xDropsDraft(recording: .a, draftOpen: true, take: .plain))
    // Between parts nothing records: X pauses, rewinds or denies as today (decision 14).
    #expect(!xDropsDraft(recording: nil, draftOpen: true, take: .segment))
    #expect(!xDropsDraft(recording: .y, draftOpen: true, take: .segment))
}
