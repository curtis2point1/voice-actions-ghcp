import Foundation
import Testing
@testable import VoiceCore

// The desk's controller lock and speaker guard (specs/controller-lock.md, D1 to D10).

/// The chord started at `t`, Select first: its token.
private func chordStarted(_ lock: inout ControllerLock, at t: Double) -> Int? {
    _ = lock.button(.select, down: true, at: t)
    guard case .chordStarted(let token) = lock.button(.start, down: true, at: t + 0.1) else { return nil }
    return token
}

@Test func aDropDuringALockChordSpendsItSoTheLockAndGuardStay() {
    // The landing review's finding 3: the chord pressed to lock, the Shokz drop inside its second.
    var lock = ControllerLock()
    guard let token = chordStarted(&lock, at: 0) else { Issue.record("no chord"); return }
    #expect(lock.outputChanged(from: "bluetooth", to: "other") == .locked(.automatic, guardOn: true))
    #expect(lock.chordHeld(token: token) == nil)   // no unlock, no speakers chosen
    #expect(lock.lock == .automatic && lock.guardOn)
    #expect(lock.button(.select, down: false, at: 1.2) == .swallowed)
    #expect(lock.button(.start, down: false, at: 1.3) == .swallowed)   // spent: no tone at its release
}

@Test func aDropDuringAnUnlockChordKeepsTheManualLockAndTheGuard() {
    var lock = ControllerLock(lock: .manual)
    guard let token = chordStarted(&lock, at: 0) else { Issue.record("no chord"); return }
    #expect(lock.outputChanged(from: "call", to: "other") == .guardOn)
    #expect(lock.chordHeld(token: token) == nil)
    #expect(lock.lock == .manual && lock.guardOn)
}

@Test func aHeadsetConnectLiftingAnAutomaticLockSpendsAChordSoItCantLockByHand() {
    // The phone's parity (its headsetConnected): the chord held to unlock, the Shokz back first.
    var lock = ControllerLock()
    _ = lock.outputChanged(from: "bluetooth", to: "other")
    guard let token = chordStarted(&lock, at: 5) else { Issue.record("no chord"); return }
    #expect(lock.outputChanged(from: "other", to: "bluetooth") == .headsetBack(lifted: true, guardEnded: true))
    #expect(lock.chordHeld(token: token) == nil)   // not a manual lock
    #expect(lock.lock == .off && !lock.guardOn)
    _ = lock.button(.select, down: false, at: 6.2)
    #expect(lock.button(.start, down: false, at: 6.3) == .swallowed)
}

@Test func aGuardEndingUnderAManualLockLeavesAnUnlockChordToToggle() {
    // As the phone: only a lifted automatic lock spends the chord at a connect.
    var lock = ControllerLock(lock: .manual)
    _ = lock.outputChanged(from: "bluetooth", to: "other")
    guard let token = chordStarted(&lock, at: 5) else { Issue.record("no chord"); return }
    #expect(lock.outputChanged(from: "other", to: "bluetooth") == .headsetBack(lifted: false, guardEnded: true))
    #expect(lock.chordHeld(token: token) == .unlocked(guardEnded: false))
}

@Test func theBridgeIsMatchedByItsServerInEitherStart() {
    #expect(isBridgeCommand("node /Users/user/dev/personal/voice-actions/bridge/src/server.ts\n"))   // bridge/bin/start
    #expect(isBridgeCommand("node src/server.ts"))                                                      // npm start, README
    #expect(isBridgeCommand("/opt/homebrew/bin/node src/server.ts"))
    #expect(!isBridgeCommand("vim src/server.ts"))
    #expect(!isBridgeCommand("node src/other.ts"))
}

@Test func playingHereTellsALocalPlayerFromThePhonesPost() {
    #expect(playingHere(Data(#"{"pid":5,"session":"supa-t1","file":"/x/run/tmp/supa-t1/last.pcm.part"}"#.utf8)))
    #expect(!playingHere(Data(#"{"pid":5,"session":"supa-t1","file":""}"#.utf8)))   // phone mode
    #expect(!playingHere(Data(#"{"pid":5,"session":"supa-t1"}"#.utf8)))
    #expect(!playingHere(Data("not json".utf8)))
    // The pattern finds va-speak's ffplay, never its curl POST.
    let found = { (s: String) in s.range(of: localSpeechAudioPattern, options: .regularExpression) != nil }
    #expect(found("/opt/homebrew/bin/ffplay -nodisp -autoexit -loglevel error -window_title va-speak -f s16le -i -"))
    #expect(!found("curl -sS -N --fail -K - -A va-speak --connect-timeout 1 http://127.0.0.1:8787/remote/speak"))
}

/// The chord pressed at `t`, Select first, and held to its timer: what the toggle returned.
private func gesture(_ lock: inout ControllerLock, at t: Double) -> LockChange? {
    #expect(lock.button(.select, down: true, at: t) == (lock.isLocked ? .ignored(cue: true) : .pass))
    guard case .chordStarted(let token) = lock.button(.start, down: true, at: t + 0.1) else {
        Issue.record("no chord")
        return nil
    }
    let change = lock.chordHeld(token: token)
    #expect(lock.button(.select, down: false, at: t + 1.3) == .swallowed)
    #expect(lock.button(.start, down: false, at: t + 1.4) == .swallowed)
    return change
}

@Test func theChordLocksAndUnlocksAtItsTimer() {
    var lock = ControllerLock()
    #expect(gesture(&lock, at: 0) == .locked(.manual, guardOn: false))
    #expect(lock.lock == .manual)
    #expect(gesture(&lock, at: 10) == .unlocked(guardEnded: false))
    #expect(lock.lock == .off)
}

@Test func eitherButtonFirstStartsTheChord() {
    var lock = ControllerLock()
    #expect(lock.button(.start, down: true, at: 0) == .pass)
    guard case .chordStarted(let token) = lock.button(.select, down: true, at: 0.05) else { Issue.record("no chord"); return }
    #expect(lock.chordHeld(token: token) == .locked(.manual, guardOn: false))
}

@Test func aChordReleasedEarlyTogglesNothingAndFiresNoTap() {
    var lock = ControllerLock()
    #expect(lock.button(.select, down: true, at: 0) == .pass)
    guard case .chordStarted(let token) = lock.button(.start, down: true, at: 0.1) else { Issue.record("no chord"); return }
    // A ragged release: Select up first, then Start. Neither up is passed, so no Select tap.
    #expect(lock.button(.select, down: false, at: 0.5) == .swallowed)
    #expect(lock.chordHeld(token: token) == nil)   // the timer finds it broken
    #expect(lock.button(.start, down: false, at: 0.6) == .chordShort(locked: false, cue: false))
    #expect(lock.lock == .off)
    // The next presses are plain again.
    #expect(lock.button(.select, down: true, at: 2) == .pass)
    #expect(lock.button(.select, down: false, at: 2.1) == .pass)
}

@Test func aBrokenChordPressedAgainStaysSwallowedUntilBothAreUp() {
    var lock = ControllerLock()
    _ = lock.button(.select, down: true, at: 0)
    guard case .chordStarted(let token) = lock.button(.start, down: true, at: 0.1) else { Issue.record("no chord"); return }
    #expect(lock.button(.select, down: false, at: 0.3) == .swallowed)
    #expect(lock.button(.select, down: true, at: 0.5) == .swallowed)   // back down: no new chord, no tap
    #expect(lock.chordHeld(token: token) == nil)
    #expect(lock.button(.select, down: false, at: 1.2) == .swallowed)
    #expect(lock.button(.start, down: false, at: 1.3) == .chordShort(locked: false, cue: false))
}

@Test func aShortChordWhileLockedGivesTheLockedCueWithinItsLimit() {
    var lock = ControllerLock(lock: .manual)
    #expect(lock.button(.select, down: true, at: 0) == .ignored(cue: true))
    guard case .chordStarted = lock.button(.start, down: true, at: 0.1) else { Issue.record("no chord"); return }
    _ = lock.button(.select, down: false, at: 0.4)
    // Within 2 s of the cue at Select's down: none again.
    #expect(lock.button(.start, down: false, at: 0.5) == .chordShort(locked: true, cue: false))
    _ = lock.button(.start, down: true, at: 5)
    guard case .chordStarted = lock.button(.select, down: true, at: 5.1) else { Issue.record("no chord"); return }
    _ = lock.button(.select, down: false, at: 5.3)
    #expect(lock.button(.start, down: false, at: 5.4) == .chordShort(locked: true, cue: false))   // Start's down cued at 5
    #expect(lock.lock == .manual)
}

@Test func lockedPressesAreIgnoredWithOneCuePerInterval() {
    var lock = ControllerLock(lock: .manual)
    #expect(lock.button(.a, down: true, at: 0) == .ignored(cue: true))
    #expect(lock.button(.a, down: true, at: 0.1) == .swallowed)   // a repeat: no cue
    #expect(lock.button(.a, down: false, at: 0.5) == .swallowed)  // its release acts on nothing
    #expect(lock.button(.b, down: true, at: 1) == .ignored(cue: false))   // within 2 s
    _ = lock.button(.b, down: false, at: 1.1)
    #expect(lock.button(.x, down: true, at: 2.1) == .ignored(cue: true))
    #expect(lock.dpad(at: 2.5) == false)
    #expect(lock.dpad(at: 4.2) == true)
    var open = ControllerLock()
    #expect(open.dpad(at: 0) == nil)
}

@Test func repeatsOfAPassedPressPassAsBefore() {
    var lock = ControllerLock()
    #expect(lock.button(.b, down: true, at: 0) == .pass)
    #expect(lock.button(.b, down: true, at: 0.1) == .pass)
    #expect(lock.button(.b, down: false, at: 0.2) == .pass)
    #expect(lock.button(.b, down: false, at: 0.3) == .swallowed)   // no second release
}

@Test func aButtonHeldThroughTheLockHasAReleaseThatActsOnNothing() {
    // By the gesture: A held (a take), then the chord.
    var lock = ControllerLock()
    #expect(lock.button(.a, down: true, at: 0) == .pass)
    #expect(gesture(&lock, at: 0.5) == .locked(.manual, guardOn: false))
    #expect(lock.button(.a, down: false, at: 2) == .swallowed)
    // By a headset drop: Y held, then the output moves to the speakers; and once unlocked again its
    // release still finds nothing, so no gate stays down.
    var dropped = ControllerLock()
    #expect(dropped.button(.y, down: true, at: 0) == .pass)
    #expect(dropped.outputChanged(from: "call", to: "other") == .locked(.automatic, guardOn: true))
    #expect(dropped.outputChanged(from: "other", to: "bluetooth") == .headsetBack(lifted: true, guardEnded: true))
    #expect(dropped.button(.y, down: false, at: 3) == .swallowed)
    #expect(dropped.button(.y, down: true, at: 4) == .pass)
}

@Test func aDropLocksAutomaticallyAndGuards() {
    var lock = ControllerLock()
    #expect(lock.outputChanged(from: "bluetooth", to: "other") == .locked(.automatic, guardOn: true))
    #expect(lock.lock == .automatic && lock.guardOn)
    #expect(lock.button(.b, down: true, at: 0) == .ignored(cue: true))
}

@Test func onlyAChangeBetweenAHeadsetAndTheSpeakerCounts() {
    var lock = ControllerLock()
    #expect(lock.outputChanged(from: "bluetooth", to: "call") == nil)   // a take's call link
    #expect(lock.outputChanged(from: "call", to: "bluetooth") == nil)
    #expect(lock.outputChanged(from: "other", to: "other") == nil)      // speakers to a display's
    #expect(lock.outputChanged(from: "other", to: "bluetooth") == nil)  // a headset with nothing to end
    #expect(lock.lock == .off && !lock.guardOn)
}

@Test func aHeadsetConnectLiftsAnAutomaticLockButNotAManualOne() {
    var automatic = ControllerLock()
    _ = automatic.outputChanged(from: "bluetooth", to: "other")
    #expect(automatic.outputChanged(from: "other", to: "bluetooth") == .headsetBack(lifted: true, guardEnded: true))
    #expect(automatic.lock == .off && !automatic.guardOn)

    var manual = ControllerLock(lock: .manual)
    #expect(manual.outputChanged(from: "bluetooth", to: "other") == .guardOn)   // a drop while locked by hand
    #expect(manual.lock == .manual && manual.guardOn)
    #expect(manual.outputChanged(from: "other", to: "call") == .headsetBack(lifted: false, guardEnded: true))
    #expect(manual.lock == .manual && !manual.guardOn)
    #expect(manual.button(.a, down: true, at: 0) == .ignored(cue: true))
}

@Test func anUnlockWithNoHeadsetChoosesTheSpeakerUntilTheNextDrop() {
    var lock = ControllerLock()
    _ = lock.outputChanged(from: "bluetooth", to: "other")
    #expect(gesture(&lock, at: 0) == .unlocked(guardEnded: true))
    #expect(lock.lock == .off && !lock.guardOn)
    // On the speakers now: another speaker change guards nothing; a headset back and gone again does.
    #expect(lock.outputChanged(from: "other", to: "other") == nil)
    #expect(lock.outputChanged(from: "other", to: "bluetooth") == nil)
    #expect(lock.outputChanged(from: "bluetooth", to: "other") == .locked(.automatic, guardOn: true))
}

@Test func aLockByHandOnTheSpeakersGuardsNothing() {
    // Locking by hand on the speakers with no guard: the guard stays off.
    var lock = ControllerLock()
    #expect(gesture(&lock, at: 0) == .locked(.manual, guardOn: false))
    #expect(!lock.guardOn)
}

@Test func aControllerReconnectLiftsNoLock() {
    var lock = ControllerLock()
    _ = lock.outputChanged(from: "bluetooth", to: "other")
    _ = lock.button(.select, down: true, at: 0)
    guard case .chordStarted(let token) = lock.button(.start, down: true, at: 0.1) else { Issue.record("no chord"); return }
    lock.controllerDisconnected()
    #expect(lock.chordHeld(token: token) == nil)   // the chord forgotten
    #expect(lock.lock == .automatic && lock.guardOn)
    #expect(lock.button(.select, down: true, at: 5) == .ignored(cue: true))
}

@Test func theStartKeepsALeftGuardOnlyOnTheSpeaker() {
    #expect(guardAtStart(fileLeft: false, route: "other") == GuardAtStart.none)
    #expect(guardAtStart(fileLeft: true, route: "other") == .keep)
    #expect(guardAtStart(fileLeft: true, route: "bluetooth") == .remove)
    #expect(guardAtStart(fileLeft: true, route: "call") == .remove)
    let kept = ControllerLock(start: .keep)
    #expect(kept.lock == .automatic && kept.guardOn)
    let removed = ControllerLock(start: .remove)
    #expect(removed.lock == .off && !removed.guardOn)
    // A kept guard lifts at a headset connect, as after a drop.
    var restarted = ControllerLock(start: .keep)
    #expect(restarted.outputChanged(from: "other", to: "bluetooth") == .headsetBack(lifted: true, guardEnded: true))
}

@Test func headsetRoutes() {
    #expect(isHeadsetRoute("bluetooth") && isHeadsetRoute("call"))
    #expect(!isHeadsetRoute("other") && !isHeadsetRoute(""))
}

@Test func theRemoteFlagCountsOnlyARunningBridge() {
    #expect(remoteFlagPid("70342\n") == 70342)
    #expect(remoteFlagPid("") == nil && remoteFlagPid("1") == nil && remoteFlagPid("x") == nil)
    #expect(isBridgeCommand("node /Users/user/dev/personal/voice-actions/bridge/src/server.ts"))
    #expect(!isBridgeCommand("/bin/zsh /Users/user/dev/personal/voice-actions/mac/bin/va-speak short Hi"))
    #expect(!isBridgeCommand(nil))
}

@Test func theMacModeStopFindsEachLocalRunsMainProcessAndItsTree() {
    // stop.sh 100 → va-speak 200 (main) → subshell 201 → ffplay 300, and 201's copy loop 302;
    // va-speak 200's intro, va-speak 210 → say 310; a phone item, va-speak 400 → curl 401 (no audio);
    // a session's own say 500 under va-play 90.
    let parents = [200: 100, 201: 200, 300: 201, 302: 201, 210: 200, 310: 210, 400: 100, 401: 400, 500: 90]
    let speakers: Set<Int> = [200, 201, 210, 400]
    #expect(localSpeakerRoots(audio: [300, 310, 500], speakers: speakers, parents: parents) == [200])
    #expect(localSpeakerRoots(audio: [], speakers: speakers, parents: parents).isEmpty)
    // The phone's run is left alone: nothing local under it.
    let tree = pidsUnder([200], matching: [200, 201, 210, 300, 302, 310, 400, 401, 500], parents: parents)
    #expect(Set(tree) == [200, 201, 210, 300, 302, 310])
    #expect(pidsUnder([], matching: [200], parents: parents).isEmpty)
    // playing.json's own pid as the start, as macModeGuard passes it.
    #expect(localSpeakerRoots(audio: [201], speakers: speakers, parents: parents) == [200])
}
