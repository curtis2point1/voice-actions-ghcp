import Foundation
import Testing
@testable import VoiceCore

@Test func recordingButtonsNeedThreeTenths() {
    #expect(!holdCounts(.a, seconds: 0.29))
    #expect(holdCounts(.a, seconds: 0.3))
    #expect(!holdCounts(.y, seconds: 0.1))
    #expect(holdCounts(.y, seconds: 2))
}

@Test func rAndBNeedHalfASecondAndTheOtherHoldsOne() {
    #expect(!holdCounts(.r, seconds: 0.49))   // a brush on the shoulder button does nothing
    #expect(holdCounts(.r, seconds: 0.5))     // accept the suggested reply
    #expect(minimumHold(.r) == 0.5)
    #expect(!holdCounts(.b, seconds: 0.49))
    #expect(holdCounts(.b, seconds: 0.5))     // allow, or go ahead (1 s until 2026-11-13)
    #expect(minimumHold(.b) == 0.5)
    #expect(!holdCounts(.x, seconds: 0.49))
    #expect(holdCounts(.x, seconds: 0.5))     // deny, or pause for now (1 s until 2026-11-13)
    #expect(!holdCounts(.l, seconds: 1.99))   // a tap: jump
    #expect(holdCounts(.l, seconds: 2.0))     // a hold: close the tab in front (0.5 s until 2026-11-16, 1 s until 2026-11-13)
}

@Test func everyHoldThatActsIsHalfASecondButLs() {
    // One time for every hold that acts (Curtis, 2026-11-13); A, Y and Start's is the shortest take.
    for button in [Button.r, .b, .x, .select] { #expect(minimumHold(button) == 0.5) }
    for button in [Button.a, .y, .start] { #expect(minimumHold(button) == 0.3) }
    // L's close is 2 s, so a tab isn't closed by accident (Curtis, 2026-11-16).
    #expect(minimumHold(.l) == 2.0)
}

@Test func startTapsBeginAndFinishACommandTake() {
    #expect(startTap(recording: nil, delivering: false) == .begin)
    #expect(startTap(recording: .start, delivering: false) == .finish)
    #expect(startTap(recording: .a, delivering: false) == .ignore)    // A is recording
    #expect(startTap(recording: nil, delivering: true) == .ignore)    // the last take is still going out
}

@Test func anXPressDropsATakeOnlyWhileOneRecords() {
    // A, Y or Start recording: X's press drops the take at once.
    for button in [Button.a, .y, .start] { #expect(xDropsTake(recording: button)) }
    // Nothing recording: X pauses, rewinds, denies or types its quick reply, as before.
    #expect(!xDropsTake(recording: nil))
}

@Test func theTapAfterALostStartTakeEndsNothing() {
    // va-record died mid-take and "Can't record." was said: the next tap is that take's second tap.
    #expect(startTap(recording: nil, delivering: false, sinceLostTake: 4.2) == .endsLostTake)
    // Past startMaxTake the take would have ended by itself: a tap begins a new one.
    #expect(startTap(recording: nil, delivering: false, sinceLostTake: startMaxTake) == .begin)
    #expect(startTap(recording: nil, delivering: false, sinceLostTake: nil) == .begin)
    // A new take is recording (A), or one is going out: as before.
    #expect(startTap(recording: .a, delivering: false, sinceLostTake: 2) == .ignore)
    #expect(startTap(recording: nil, delivering: true, sinceLostTake: 2) == .endsLostTake)
}

@Test func aTapNeedsTheHardwaresFormat() {
    #expect(tapFormatUsable(sampleRate: 16000, channels: 1, hardwareRate: 16000, hardwareChannels: 1))
    #expect(tapFormatUsable(sampleRate: 48000, channels: 2, hardwareRate: 48000, hardwareChannels: 2))
    // The 2026-11-12 crash: the Shokz switched to 16 kHz under an engine still set for the old format.
    #expect(!tapFormatUsable(sampleRate: 48000, channels: 1, hardwareRate: 16000, hardwareChannels: 1))
    #expect(!tapFormatUsable(sampleRate: 16000, channels: 2, hardwareRate: 16000, hardwareChannels: 1))
    #expect(!tapFormatUsable(sampleRate: 0, channels: 0, hardwareRate: 0, hardwareChannels: 0))   // no input
}

@Test func transcriptIsJoinedAndTrimmed() {
    #expect(cleanTranscript("\n Hello there.\n How are you?\n") == "Hello there. How are you?")
    #expect(cleanTranscript("\n One line with a leading space.\n") == "One line with a leading space.")
}

@Test func tagsAloneAreEmpty() {
    #expect(cleanTranscript("\n [BLANK_AUDIO]\n") == "")
    #expect(cleanTranscript(" [MUSIC] [BLANK_AUDIO]") == "")
    #expect(cleanTranscript(" (wind blowing)\n") == "")
    #expect(cleanTranscript("") == "")
    #expect(cleanTranscript(" [BLANK_AUDIO] Run the tests.") == "Run the tests.")
}

@Test func punctuationAloneIsEmpty() {
    #expect(cleanTranscript("\n -\n") == "")
    #expect(cleanTranscript(" ... ") == "")
    #expect(cleanTranscript(" 42.") == "42.")
}

@Test func whatWhisperHearsInSilenceIsEmpty() {
    #expect(cleanTranscript("\n Thank you.\n") == "")
    #expect(cleanTranscript(" you") == "")
    #expect(cleanTranscript(" Thanks for watching!") == "")
    #expect(cleanTranscript(" Thank you for the summary, now run the tests.") == "Thank you for the summary, now run the tests.")
}

@Test func aQuietTakeIsSilence() {
    #expect(isSilent(level: 0))
    #expect(isSilent(level: 0.001))     // -60 dB, the average of a take with nobody speaking
    #expect(!isSilent(level: 0.01))     // -40 dB
    #expect(levelDB(1) == 0)
}

@Test func theMicrophoneIsLiveOnceABufferHasAlmostNoExactZeros() {
    let quiet = (0..<1000).map { Float(($0 % 7) + 1) * 0.00001 }   // a quiet room's noise floor
    #expect(micIsLive(quiet))
    var oneZero = quiet; oneZero[500] = 0
    #expect(micIsLive(oneZero))                                     // 0.1 %
    var burst = [Float](repeating: 0, count: 1000)
    for i in 0..<320 { burst[i] = quiet[i] }
    #expect(!micIsLive(burst))                                      // a start-up burst, 68 % zeros
    #expect(!micIsLive([Float](repeating: 0, count: 1000)))
    #expect(!micIsLive([]))
}

@Test func aGoesToTheFocusedTab() {
    #expect(aTarget(focusedTab: "79567E47-8273-44F3-9AE4-88942452CBA3\n") == "supa-79567e47-8273-44f3-9ae4-88942452cba3")
    #expect(aTarget(focusedTab: nil) == nil)
    #expect(aTarget(focusedTab: " \n") == nil)
}

@Test func refusalsAreSpoken() {
    #expect(refusalSpeech(sendExit: 0) == nil)
    #expect(refusalSpeech(sendExit: 2) == "No session. Hold Y to start one.")
    #expect(refusalSpeech(sendExit: 3) == "Answer the request first.")
    #expect(refusalSpeech(sendExit: 4) == "That session isn't waiting for voice. Hold Y to start one.")
}

@Test func bAndXAnswerOnlyAWaitingRequest() throws {
    let request = PermissionRequest(nonce: "N-1", session: "supa-1", text: "t", at: 1, pid: 42, spoken: true)
    #expect(decisionData(for: .r, request: request) == nil)   // R allowed from 2026-11-12 to 2026-11-13; now B
    let allow = try #require(decisionData(for: .b, request: request))
    #expect(String(decoding: allow, as: UTF8.self) == #"{"decision":"allow","nonce":"N-1"}"#)
    let deny = try #require(decisionData(for: .x, request: request))
    #expect(String(decoding: deny, as: UTF8.self) == #"{"decision":"deny","nonce":"N-1"}"#)
    #expect(requestToAnswer(front: "supa-1", []) == nil)
    #expect(decisionData(for: .y, request: request) == nil)
    #expect(decisionData(for: .a, request: request) == nil)
}

@Test func heldQuickRepliesGoAheadOrAskForMoreDetail() {
    #expect(quickReply(.b) == "Yes, proceed.")
    // "Pause for now." until 2026-11-16 (VA-77).
    #expect(quickReply(.x) == "I didn't follow your last reply. Explain it again in more detail, in plain words.")
    #expect(quickReply(.a) == nil)
    #expect(quickReply(.y) == nil)
    #expect(quickReply(.r) == nil)   // R's recommendation reply is acceptStep's
}

@Test func doubleTapsAskForTheRecommendationWhatsNextOrARecap() {
    #expect(quickReply(.r, double: true) == "What is your recommendation?")
    #expect(quickReply(.b, double: true) == "What's open and what's the next step?")
    #expect(quickReply(.x, double: true) == "In two sentences, recap what you've recently completed.")
    for button in [Button.a, .start, .l, .select] { #expect(quickReply(button, double: true) == nil) }
}

@Test func yDoubleTappedAsksWhetherTheTabIsDoneAndCanClose() {
    // Curtis, 2026-11-13, 12:38 and 12:42; A's double tap is the status (statusTapped), not a reply.
    #expect(quickReply(.y, double: true) == "Is the work in this tab complete, and can it be closed?")
    #expect(quickReply(.y) == nil)
}

@Test func quickReplyIsRefusedOnlyOnADialog() {
    // B and X's quick reply uses A's rule: queued during a turn, refused on a dialog.
    for status in ["idle", "shell", "busy", nil] as [String?] {
        #expect(typingRefusal(status: status) == nil)
    }
    #expect(typingRefusal(status: "waiting") == "Answer the request first.")
}

@Test func speechGoesThroughVaSpeak() {
    #expect(speakArguments(mac: "/m", text: "Didn't catch that.") == ["/m/bin/va-speak", "short", "Didn't catch that."])
    #expect(speakArguments(mac: "/m", text: "Didn't catch that.", extraLeadMS: silentTakeExtraLeadMS)
            == ["VA_EXTRA_LEAD_MS=1100", "/m/bin/va-speak", "short", "Didn't catch that."])
}

@Test func inMacModeVaSpeakMarksTheRequestSpokenOnceThePhoneSaysIt() {
    let pending = "/r/pending/supa-ab/n1.json"
    #expect(speakArguments(mac: "/m", text: "Work requests approval for: run tests.", spokenMark: pending)
            == ["VA_SPEAK_SPOKEN_MARK=\(pending)", "/m/bin/va-speak", "short", "Work requests approval for: run tests."])
    // A landing's request is in the intro of its summaries.
    #expect(speakArguments(mac: "/m", text: "Done.", kind: "summary", session: "supa-ab", intro: "Work. Work requests approval for: run tests.",
                           waiting: ["/r/waiting/supa-ab/1.5.txt"], extraLeadMS: 1100, spokenMark: pending)
            == ["VA_EXTRA_LEAD_MS=1100", "VA_SPEAK_SPOKEN_MARK=\(pending)", "/m/bin/va-speak", "summary", "Done.", "supa-ab",
                "--intro", "Work. Work requests approval for: run tests.", "--waiting", "/r/waiting/supa-ab/1.5.txt"])
}

@Test func aPromptAButtonSentGetsItsOwnShortLineFromClaudesSide() {
    #expect(sentPromptSpeech(recommendationReply) == "Great, I'll go with my recommendation.")
    #expect(sentPromptSpeech(quickReply(.r, double: true)!) == "I'll put together a recommendation.")
    #expect(sentPromptSpeech(quickReply(.b)!) == "Great, I'll proceed.")
    #expect(sentPromptSpeech(quickReply(.b, double: true)!) == "I'll check next steps!")
    #expect(sentPromptSpeech(quickReply(.x)!) == "Okay, I'll explain further.")
    #expect(sentPromptSpeech(quickReply(.x, double: true)!) == "I'll put together a recap.")
    #expect(sentPromptSpeech(quickReply(.y, double: true)!) == "I'll check if we're done here.")
    // Any other prompt is R's accepted suggestion, whose words were said after the summary.
    #expect(sentPromptSpeech("Run `mac/bin/test` again") == acceptedSuggestionSpeech)
    // Each fixed prompt has its own line, so the line says which button counted.
    let fixed = [recommendationReply]
        + [(Button.r, true), (.b, false), (.b, true), (.x, false), (.x, true), (.y, true)]
        .map { quickReply($0.0, double: $0.1)! }
    #expect(Set(fixed).isSubset(of: Set(sentPromptSpeeches.keys)))
    let lines = fixed.map(sentPromptSpeech) + [acceptedSuggestionSpeech, statusPrompt]
    #expect(Set(lines).count == lines.count)
}

@Test func arrivalSummarySavesAndNamesItsWaitingFiles() {
    #expect(speakArguments(mac: "/m", text: "Done.", kind: "summary", session: "supa-ab",
                           waiting: ["/r/waiting/supa-ab/1.5.txt", "/r/waiting/supa-ab/2.5.txt"])
            == ["/m/bin/va-speak", "summary", "Done.", "supa-ab", "--waiting",
                "/r/waiting/supa-ab/1.5.txt", "/r/waiting/supa-ab/2.5.txt"])
    #expect(speakArguments(mac: "/m", text: "Done.", kind: "summary", session: "supa-ab")
            == ["/m/bin/va-speak", "summary", "Done.", "supa-ab"])
    // The tab's name is the intro, said first and not saved, so a replay is the summary alone.
    #expect(speakArguments(mac: "/m", text: "Done.", kind: "summary", session: "supa-ab", intro: "Voice work.",
                           waiting: ["/r/waiting/supa-ab/1.5.txt"])
            == ["/m/bin/va-speak", "summary", "Done.", "supa-ab", "--intro", "Voice work.", "--waiting", "/r/waiting/supa-ab/1.5.txt"])
    // No session, no waiting files: they would be read as the session.
    #expect(speakArguments(mac: "/m", text: "Done.", kind: "summary", waiting: ["/w/1.txt"])
            == ["/m/bin/va-speak", "summary", "Done."])
}

@Test func replayGoesThroughVaSpeak() {
    #expect(replayArguments(mac: "/m", session: "supa-ab") == ["/m/bin/va-speak", "replay", "supa-ab"])
    #expect(replayArguments(mac: "/m", session: "supa-ab", waiting: ["/w/1.txt"])
            == ["/m/bin/va-speak", "replay", "supa-ab", "--waiting", "/w/1.txt"])
}

@Test func xHeldHalfASecondDenies() {
    for (playing, paused, saved) in [(false, false, false), (true, false, true), (false, true, true)] {
        #expect(xAction(held: 0.5, playing: playing, paused: paused, saved: saved) == .deny)
        #expect(xAction(held: 2.5, playing: playing, paused: paused, saved: saved) == .deny)
    }
}

@Test func xTapPausesRewindsOrRewindsFromTheEnd() {
    #expect(xAction(held: 0.2, playing: true, paused: false, saved: true) == .pause)
    #expect(xAction(held: 0.2, playing: true, paused: false, saved: false) == .pause)
    // Paused: a step back, staying paused. X never resumes (B does).
    #expect(xAction(held: 0.49, playing: false, paused: true, saved: true) == .rewind)
    #expect(xAction(held: 0.2, playing: false, paused: true, saved: false) == .rewind)
    // Neither (Curtis, 2026-11-14): the last summary, saved where it can be offered (canRewindFromEnd), 10 s before its end.
    #expect(xAction(held: 0.2, playing: false, paused: false, saved: true) == .rewindFromEnd)
    #expect(xAction(held: 0, playing: false, paused: false, saved: false) == .nothingToReplay)
    #expect(XAction.rewindFromEnd.rawValue == "rewind from end")
    // A summary playing while another is paused: the tap pauses the one you hear.
    #expect(xAction(held: 0.2, playing: true, paused: true, saved: true) == .pause)
}

@Test func xPausesOrRewindsAtTheFirstReleaseAndRewindsFromTheEndAfterTheWindow() {
    // The first release pauses, or rewinds a pause, at once; with neither it waits for the window.
    #expect(xTapAction(.first, actedAtFirst: false, playing: true, paused: false, saved: true) == .pause)
    #expect(xTapAction(.first, actedAtFirst: false, playing: true, paused: true, saved: true) == .pause)
    #expect(xTapAction(.first, actedAtFirst: false, playing: false, paused: true, saved: true) == .rewind)
    #expect(xTapAction(.first, actedAtFirst: false, playing: false, paused: false, saved: true) == nil)
    // The single tap: nothing more after the first release paused or rewound, so it never goes to the end then.
    #expect(xTapAction(.single, actedAtFirst: true, playing: false, paused: true, saved: true) == nil)
    #expect(xTapAction(.single, actedAtFirst: true, playing: false, paused: false, saved: true) == nil)
    // Otherwise as xAction: from the end, or what began in the window.
    #expect(xTapAction(.single, actedAtFirst: false, playing: false, paused: false, saved: true) == .rewindFromEnd)
    #expect(xTapAction(.single, actedAtFirst: false, playing: false, paused: false, saved: false) == .nothingToReplay)
    #expect(xTapAction(.single, actedAtFirst: false, playing: true, paused: false, saved: false) == .pause)   // started in the window
    #expect(xTapAction(.single, actedAtFirst: false, playing: false, paused: true, saved: true) == .rewind)  // paused in the window
    // A double tap sends the recap and leaves a pause as it is.
    #expect(xTapAction(.double, actedAtFirst: true, playing: false, paused: true, saved: true) == nil)
    #expect(xTapAction(.double, actedAtFirst: false, playing: true, paused: false, saved: true) == nil)
}

@Test func aYTapCancelsKeptPartsAndOtherwiseDoesNothing() {
    // specs/parts-listen-between.md, decision 1 (Curtis, 2026-11-19): X's tap no longer cancels them
    // (xTapAction has no cancel at all); a single Y tap does, once its window has passed.
    #expect(yTapAction(draftOpen: true) == .cancelDraft)
    #expect(yTapAction(draftOpen: false) == .nothing)
    #expect(YTapAction.cancelDraft.rawValue == "cancel draft")
}

@Test func anAPressInPartsModeKeepsThePauseAndHoldToSendStops() {
    // Decisions 3, 4 and 10: every A press in parts mode (a tap's press too) keeps a summary paused;
    // hold-to-send's plain take stops speech and cancels a pause as before.
    #expect(aPressSpeech(.opensDraft) == .keepPause)
    #expect(aPressSpeech(.segment) == .keepPause)
    #expect(aPressSpeech(.plain) == .stop)
    #expect(PressSpeech.keepPause.rawValue == "kept pause")
    // Decision 9: the phone's `stop` keeps it only for A in the Mac's parts mode.
    #expect(remoteStopSpeech(button: .a, mode: .parts) == .keepPause)
    #expect(remoteStopSpeech(button: .a, mode: .holdToSend) == .stop)
    #expect(remoteStopSpeech(button: .y, mode: .parts) == .stop)
    #expect(remoteStopSpeech(button: .start, mode: .parts) == .stop)
    #expect(remoteStopSpeech(button: nil, mode: .parts) == .stop)   // an older phone
}

@Test func keepingAPauseSparesThePausedVaSpeakAndItsChildren() {
    // 100 is the va-speak being paused, with its curl (101, through a subshell 102) and ffplay (103);
    // 200 is another va-speak (a short line) and 201 its curl; 300's parent is unknown.
    let parents = [100: 50, 101: 102, 102: 100, 103: 100, 200: 60, 201: 200, 300: 1]
    #expect(speechPidsToStop(matching: [100, 101, 103, 200, 201, 300], parents: parents, sparing: [100]) == [200, 201, 300])
    // A pause already there whose download still runs (paused.json's download_pid, 200) is spared too,
    // with the playing one, so a resume follows it to its end.
    #expect(speechPidsToStop(matching: [100, 101, 200, 201, 300], parents: parents, sparing: [100, 200]) == [300])
    // Nothing to spare: every speech process stops, as stopSpeech() does.
    #expect(speechPidsToStop(matching: [100, 200], parents: parents, sparing: []) == [100, 200])
    // A cycle in a racing ps read doesn't hang the walk.
    #expect(speechPidsToStop(matching: [7], parents: [7: 8, 8: 7], sparing: [100]) == [7])
}

@Test func aPlayingReplaysDownloadIsReadFromItsCommandLine() {
    #expect(replayDownloadPid(command: "/bin/zsh /x/mac/bin/va-speak replay supa-1 12.500 --download-pid 4242 --waiting /x/a.txt") == 4242)
    #expect(replayDownloadPid(command: "/bin/zsh /x/mac/bin/va-speak replay supa-1 12.500") == nil)
    #expect(replayDownloadPid(command: "/bin/zsh /x/mac/bin/va-speak replay supa-1 0 --download-pid") == nil)
    // As `ps -o command=` prints it, with its newline, and the pid last (landing review).
    #expect(replayDownloadPid(command: "/bin/zsh /x/mac/bin/va-speak replay supa-1 12.500 --download-pid 4242\n") == 4242)
}

@Test func aTapWithNothingKeptEndsThePauseItsPressKept() {
    // Decision 10: as its press stopped speech before; with parts kept it is the send (which ends it
    // itself) or the status.
    #expect(aTapEndsPause(take: .opensDraft, draftOpen: false))
    #expect(!aTapEndsPause(take: .segment, draftOpen: true))
    // Hold-to-send's press already stopped speech: its tap stops nothing more (landing review).
    #expect(!aTapEndsPause(take: .plain, draftOpen: false))
    #expect(!aTapEndsPause(take: .plain, draftOpen: true))
}

@Test func xTapWithPartsKeptActsOnPlaybackOrRewindsFromTheEnd() {
    // Decision 2 (Curtis, 2026-11-19): with parts kept the tap is as with none, so between parts it
    // steps the paused reply back, and with nothing paused it rewinds from the end.
    #expect(xTapAction(.first, actedAtFirst: false, playing: true, paused: false, saved: true) == .pause)
    #expect(xTapAction(.first, actedAtFirst: false, playing: false, paused: true, saved: true) == .rewind)
    #expect(xTapAction(.single, actedAtFirst: false, playing: false, paused: false, saved: true) == .rewindFromEnd)
    #expect(xTapAction(.double, actedAtFirst: false, playing: false, paused: false, saved: true) == nil)
    #expect(xAction(held: 0.5, playing: false, paused: false, saved: true) == .deny)
}

@Test func bTapSkipsAPlayingSummaryResumesAPausedOneOrReplays() {
    #expect(bTapAction(playing: true, paused: false, saved: 100) == .skip)
    // One playing while another is paused: the skip is of the one you hear.
    #expect(bTapAction(playing: true, paused: true, saved: 100) == .skip)
    #expect(bTapAction(playing: false, paused: true, saved: 100) == .resume)
    #expect(bTapAction(playing: false, paused: true, saved: nil) == .resume)
    // Neither (Curtis, 2026-11-14: B is play): the last summary from its start, as X's tap did.
    #expect(bTapAction(playing: false, paused: false, saved: 100) == .replay)
    #expect(bTapAction(playing: false, paused: false, saved: nil) == .nothingToReplay)
    #expect(BTapAction.nothingToReplay.rawValue == "nothing to replay")
}

@Test func bTapPlaysAnUnheardWaitingSummaryUnlessTheSavedOneIsNewer() {
    // AO-13: a background tab's summary that got only the tone, with nothing saved: B plays it.
    #expect(bTapAction(playing: false, paused: false, saved: nil, waiting: 200) == .playWaiting)
    // A newer waiting summary beats an older saved one (Curtis, 2026-11-17: the unheard one wins).
    #expect(bTapAction(playing: false, paused: false, saved: 100, waiting: 200) == .playWaiting)
    // A summary cut off as it played keeps its waiting file, but its last.json came after its hook's
    // start: the saved audio replays, as before.
    #expect(bTapAction(playing: false, paused: false, saved: 300, waiting: 200) == .replay)
    // Playing or paused still come first.
    #expect(bTapAction(playing: true, paused: false, saved: nil, waiting: 200) == .skip)
    #expect(bTapAction(playing: false, paused: true, saved: nil, waiting: 200) == .resume)
    #expect(BTapAction.playWaiting.rawValue == "play waiting")
}

@Test func tenSecondsBackFiveAheadNeverBeforeTheStart() {
    // Back 10 s since 2026-11-14, 15:49 (Curtis; 5 s until then); ahead 5 s since 2026-11-15 (10 s until then).
    #expect(speechStepBackSeconds == 10)
    #expect(speechStepAheadSeconds == 5)
    #expect(rewoundPosition(12.25) == 2.25)
    #expect(rewoundPosition(10) == 0)
    #expect(rewoundPosition(7.5) == 0)
    #expect(rewoundPosition(3) == 0)
    #expect(rewoundPosition(0) == 0)
    // Counted from the end (X from the end's -10): a further step back, with no floor; whoever plays it clamps at the start.
    #expect(rewoundPosition(-10) == -20)
    #expect(rewoundPosition(-20) == -30)
    #expect(skippedPosition(0) == 5)
    #expect(skippedPosition(12.25) == 17.25)
}

@Test func savedSummaryGivesItsTextAndFormat() {
    #expect(parseSavedSummary(Data(#"{"engine":"eleven","format":"pcm","text":"Done."}"#.utf8))
            == SavedSummary(text: "Done.", format: "pcm"))
    #expect(parseSavedSummary(Data(#"{"engine":"say","format":"aiff","text":"Done."}"#.utf8))?.format == "aiff")
    // Played on the phone in Mac mode: its text only.
    #expect(parseSavedSummary(Data(#"{"engine":"phone","format":"phone","text":"Done."}"#.utf8))
            == SavedSummary(text: "Done.", format: "phone"))
    // One saved before 2026-11-14 with its length: the length is ignored (Decision 10).
    #expect(parseSavedSummary(Data(#"{"engine":"eleven","format":"pcm","text":"Done.","length_s":12.25}"#.utf8))
            == SavedSummary(text: "Done.", format: "pcm"))
    #expect(parseSavedSummary(Data(#"{"text":"Done."}"#.utf8)) == SavedSummary(text: "Done.", format: ""))
    #expect(parseSavedSummary(Data("not json".utf8)) == nil)
}

@Test func xFromTheEndIsOfferedAtTheDeskWhereTheAudioIsAndInMacModeForAny() {
    // At the desk: only with its audio here; a phone one va-speak could speak only from its start.
    #expect(canRewindFromEnd(SavedSummary(text: "Done.", format: "pcm"), macMode: false))
    #expect(canRewindFromEnd(SavedSummary(text: "Done.", format: "aiff"), macMode: false))
    #expect(!canRewindFromEnd(SavedSummary(text: "Done.", format: "phone"), macMode: false))
    #expect(!canRewindFromEnd(SavedSummary(text: "Done.", format: ""), macMode: false))
    // In Mac mode: any, since only the phone knows whether it still has the audio (Decision 10).
    #expect(canRewindFromEnd(SavedSummary(text: "Done.", format: "phone"), macMode: true))
    #expect(canRewindFromEnd(SavedSummary(text: "Done.", format: "pcm"), macMode: true))
}

@Test func xFromTheEndWritesAPauseBForPlaysAndXTakesBack() throws {
    let saved = SavedSummary(text: "Done.", format: "pcm")
    let waiting = [(file: "/r/waiting/supa-ab/1.5.txt", text: "Done.\n")]
    let file = try #require(endPaused(session: "supa-ab", saved: saved, waiting: waiting))
    // At -10, 10 s before the end with no length needed, with the tab's waiting summary, so B playing it
    // to the end clears it; nothing heard.
    #expect(parsePaused(file) == PausedSpeech(session: "supa-ab", position: -10, heard: 0, waiting: ["/r/waiting/supa-ab/1.5.txt"]))
    // No va-speak paused it: B's skip never takes it for its own.
    #expect(playingPid(file) == nil)
    // B resumes it from there, which va-speak or the phone works out; X taps take it back a step at a time.
    #expect(resumeArguments(mac: "/m", paused: try #require(parsePaused(file)))
            == ["/m/bin/va-speak", "replay", "supa-ab", "-10.000", "--waiting", "/r/waiting/supa-ab/1.5.txt"])
    let rewound = try #require(rewindPaused(file))
    #expect(parsePaused(rewound) == PausedSpeech(session: "supa-ab", position: -20, heard: 0, waiting: ["/r/waiting/supa-ab/1.5.txt"]))
    // A phone one is written the same way: the phone works it out from its kept audio.
    #expect(parsePaused(try #require(endPaused(session: "supa-ab", saved: SavedSummary(text: "Ok.", format: "phone"), waiting: [])))
            == PausedSpeech(session: "supa-ab", position: -10, heard: 0))
    // A newer summary waiting while an older one is saved isn't the saved one's: left out, so it isn't deleted unheard.
    let newer = [(file: "/r/waiting/supa-ab/2.5.txt", text: "Something else.\n")]
    #expect(parsePaused(try #require(endPaused(session: "supa-ab", saved: saved, waiting: newer)))?.waiting == [])
    // A landing saves its waiting summaries joined, so they are the saved one's.
    let landed = [(file: "/w/1.5.txt", text: "One."), (file: "/w/2.5.txt", text: " Two.\n")]
    #expect(parsePaused(try #require(endPaused(session: "supa-ab", saved: SavedSummary(text: "One. Two.", format: "pcm"), waiting: landed)))?.waiting
            == ["/w/1.5.txt", "/w/2.5.txt"])
}

@Test func playingFileNamesTheSpeaker() {
    let file = #"{"pid":4242,"players":[4250,4251],"session":"supa-ab","file":"/r/tmp/supa-ab/last.pcm.part","start_s":0,"started":1762880000.25,"lead_ms":1250,"waiting":[]}"#
    #expect(playingPid(Data(file.utf8)) == 4242)
    #expect(playingPid(Data(#"{"session":"supa-ab"}"#.utf8)) == nil)
    #expect(playingPid(Data("not json".utf8)) == nil)
}

@Test func playingFileGivesTheSummaryAndItsPosition() throws {
    let file = #"{"pid":4242,"players":[4250],"session":"supa-ab","file":"/r/tmp/supa-ab/last.pcm.part","start_s":0,"started":1762880000.25,"lead_ms":500,"waiting":["/r/waiting/supa-ab/1.5.txt"]}"#
    let playing = try #require(parsePlaying(Data(file.utf8)))
    #expect(playing == PlayingSpeech(session: "supa-ab", waiting: ["/r/waiting/supa-ab/1.5.txt"], started: 1762880000.25, leadMS: 500))
    // The lead's silence isn't heard: 4 s after the first audio is 3.5 s in.
    #expect(playing.position(now: 1762880004.25) == 3.5)
    #expect(playing.position(now: 1762880000.5) == 0)
    // Before audio reaches the player, `started` is null: nothing heard yet.
    let early = try #require(parsePlaying(Data(#"{"pid":9,"session":"supa-ab","start_s":0,"started":null,"lead_ms":500,"waiting":[]}"#.utf8)))
    #expect(early.position(now: 1762880099) == 0)
    // A resumed summary starts where its pause left it.
    #expect(PlayingSpeech(session: "supa-ab", startS: 12, started: 100).position(now: 101) == 13)
    #expect(parsePlaying(Data(#"{"pid":9}"#.utf8)) == nil)
}

@Test func aSummaryIsHeardOnceThreeSecondsOfItPlayed() {
    let waiting = ["/r/waiting/supa-ab/1.5.txt"]
    let playing = PlayingSpeech(session: "supa-ab", waiting: waiting, started: 100, leadMS: 500)
    #expect(heardWaiting(playing: playing, paused: nil, now: 103.5) == waiting)
    // Cut off as it started (a follow-up begun before it played): unheard, so a prompt keeps it.
    #expect(heardWaiting(playing: playing, paused: nil, now: 102) == [])
    #expect(heardWaiting(playing: PlayingSpeech(session: "supa-ab", waiting: waiting), paused: nil, now: 500) == [])
    // Paused: by the position the pause saved.
    #expect(heardWaiting(playing: nil, paused: PausedSpeech(session: "supa-ab", position: 8, waiting: waiting), now: 0) == waiting)
    #expect(heardWaiting(playing: nil, paused: PausedSpeech(session: "supa-ab", position: 1, waiting: waiting), now: 0) == [])
    // Rewound by X taps to its start, it was still heard: by its `heard`, not where it would resume.
    #expect(heardWaiting(playing: nil, paused: PausedSpeech(session: "supa-ab", position: 0, heard: 8, waiting: waiting), now: 0) == waiting)
    // A B replay from the start carries no waiting files, so it marks nothing.
    #expect(heardWaiting(playing: PlayingSpeech(session: "supa-ab", started: 100), paused: nil, now: 200) == [])
    #expect(heardWaiting(playing: nil, paused: nil, now: 0) == [])
}

@Test func heardFilesAreTheSessionsOwn() {
    let heard: Set = ["/r/waiting/supa-ab/2.5.txt", "/r/waiting/supa-ab/1.5.txt", "/r/waiting/supa-cd/3.txt"]
    #expect(heardFiles(heard, session: "supa-ab") == ["/r/waiting/supa-ab/1.5.txt", "/r/waiting/supa-ab/2.5.txt"])
    #expect(heardFiles(heard, session: "supa-cd") == ["/r/waiting/supa-cd/3.txt"])
    #expect(heardFiles(heard, session: "supa-ef") == [])
}

@Test func pausedFileIsParsed() throws {
    let file = #"{"session":"supa-ab","position":3.25,"waiting":["/r/waiting/supa-ab/1.5.txt"],"pid":4242,"download_pid":4242}"#
    let paused = try #require(parsePaused(Data(file.utf8)))
    #expect(paused == PausedSpeech(session: "supa-ab", position: 3.25, waiting: ["/r/waiting/supa-ab/1.5.txt"], downloadPid: 4242))
    // A paused replay with no download, at a whole second (jq writes 4, not 4.0).
    let replay = try #require(parsePaused(Data(#"{"session":"supa-ab","position":4,"waiting":[],"pid":9,"download_pid":null}"#.utf8)))
    #expect(replay == PausedSpeech(session: "supa-ab", position: 4))
    #expect(parsePaused(Data(#"{"position":1}"#.utf8)) == nil)
    #expect(parsePaused(Data(#"{"session":"supa-ab"}"#.utf8)) == nil)
    // va-speak writes no `heard`: it is the position. A rewound file has its own.
    #expect(replay.heard == 4)
    let rewound = try #require(parsePaused(Data(#"{"session":"supa-ab","position":0,"heard":9.5,"waiting":[],"pid":9}"#.utf8)))
    #expect(rewound == PausedSpeech(session: "supa-ab", position: 0, heard: 9.5))
    // X from the end's position counts from the end: kept as it is, not clamped to 0 (Decision 10).
    let fromEnd = try #require(parsePaused(Data(#"{"download_pid":null,"heard":0,"position":-10,"session":"supa-ab","waiting":[]}"#.utf8)))
    #expect(fromEnd == PausedSpeech(session: "supa-ab", position: -10, heard: 0))
}

@Test func theSkipWaitsForThePauseOfTheVaSpeakItSignalled() throws {
    let file = Data(#"{"session":"supa-ab","position":3.25,"waiting":[],"pid":4242,"download_pid":null}"#.utf8)
    #expect(parsePaused(file, pausedBy: 4242) == PausedSpeech(session: "supa-ab", position: 3.25))
    // An older pause, another va-speak's, isn't this one's.
    #expect(parsePaused(file, pausedBy: 4300) == nil)
    #expect(parsePaused(Data(#"{"session":"supa-ab","position":3.25}"#.utf8), pausedBy: 4242) == nil)
}

@Test func xRewindsThePausedFileAStepAndKeepsWhatWasHeard() throws {
    let file = #"{"session":"supa-ab","position":22.5,"waiting":["/w/1.5.txt"],"pid":4242,"download_pid":4242}"#
    let once = try #require(rewindPaused(Data(file.utf8)))
    #expect(parsePaused(once) == PausedSpeech(session: "supa-ab", position: 12.5, heard: 22.5, waiting: ["/w/1.5.txt"], downloadPid: 4242))
    // Its other fields stay, the pid among them, which the skip and the queue look at.
    #expect(playingPid(once) == 4242)
    // Each further tap goes back another step, never before the start; the furthest heard stays.
    let twice = try #require(rewindPaused(once))
    #expect(parsePaused(twice) == PausedSpeech(session: "supa-ab", position: 2.5, heard: 22.5, waiting: ["/w/1.5.txt"], downloadPid: 4242))
    let thrice = try #require(rewindPaused(twice))
    #expect(parsePaused(thrice)?.position == 0)
    #expect(parsePaused(thrice)?.heard == 22.5)
    #expect(parsePaused(try #require(rewindPaused(thrice)))?.position == 0)
    #expect(rewindPaused(Data(#"{"position":1}"#.utf8)) == nil)
    #expect(rewindPaused(Data("not json".utf8)) == nil)
}

@Test func resumeReplaysFromExactlyThePositionAndFollowsTheDownload() {
    let paused = PausedSpeech(session: "supa-ab", position: 3.25, waiting: ["/w/1.5.txt", "/w/2.5.txt"], downloadPid: 4242)
    // No rewind on a resume (Curtis, 2026-11-13, 19:38): it starts where the pause is.
    #expect(resumeArguments(mac: "/m", paused: paused)
            == ["/m/bin/va-speak", "replay", "supa-ab", "3.250", "--download-pid", "4242", "--waiting", "/w/1.5.txt", "/w/2.5.txt"])
    #expect(resumeArguments(mac: "/m", paused: PausedSpeech(session: "supa-ab", position: 0))
            == ["/m/bin/va-speak", "replay", "supa-ab", "0.000"])
}

@Test func bSkipReplaysAStepPastThePause() {
    let paused = PausedSpeech(session: "supa-ab", position: 3.25, heard: 3.25, waiting: ["/w/1.5.txt"], downloadPid: 4242)
    #expect(paused.skipped == PausedSpeech(session: "supa-ab", position: 8.25, heard: 3.25, waiting: ["/w/1.5.txt"], downloadPid: 4242))
    #expect(resumeArguments(mac: "/m", paused: paused.skipped)
            == ["/m/bin/va-speak", "replay", "supa-ab", "8.250", "--download-pid", "4242", "--waiting", "/w/1.5.txt"])
}

@Test func stopPatternMatchesOnlyVaSpeakPlayers() throws {
    let pattern = try Regex(speechProcessPattern)
    let ours = [
        "/bin/zsh /Users/c/voice-actions/mac/bin/va-speak short Didn't catch that.",
        "curl -sS -N --fail -K - -A va-speak -D /x/head -H Content-Type: application/json",
        "/opt/homebrew/bin/ffplay -nodisp -autoexit -loglevel error -window_title va-speak -probesize 32",
    ]
    let others = [
        "/opt/homebrew/bin/ffplay song.mp3",
        "curl -s https://api.elevenlabs.io/v1/usage/character-stats",
        "vim mac/bin/va-speak",
        "vim mac/bin/va-speak mac/config.sh",
        "/bin/zsh -c git diff -- mac/bin/va-speak mac/config.sh",
    ]
    for line in ours { #expect(line.contains(pattern), "\(line)") }
    for line in others { #expect(!line.contains(pattern), "\(line)") }
}

@Test func tickWaitsLongerOnBluetooth() {
    #expect(tickDelayMS(transport: "blue") == 1600)
    #expect(tickDelayMS(transport: "blea") == 1600)
    #expect(tickDelayMS(transport: "bltn") == 200)   // built-in
    #expect(tickDelayMS(transport: "usb ") == 200)
    #expect(tickDelayMS(transport: "grup") == 200)   // an aggregate device
    #expect(tickDelayMS(transport: "") == 200)       // unknown
}

@Test func tonesWaitOnlyOnTheMusicLink() {
    #expect(toneLeadMS(route: "bluetooth") == 1000)   // the close tick was missed now and then at 750
    #expect(toneLeadMS(route: "call") == 0)
    #expect(toneLeadMS(route: "other") == 0)
    #expect(doneToneDelayMS == 300)   // after the mic has closed, not as it closes
    let tink = "/System/Library/Sounds/Tink.aiff"
    #expect(toneArguments(sound: tink, leadMS: 0, ffplay: "ffplay") == ["afplay", tink])
    let delayed = toneArguments(sound: tink, leadMS: 750, ffplay: "/opt/homebrew/bin/ffplay")
    #expect(delayed.first == "/opt/homebrew/bin/ffplay")
    #expect(delayed.contains("adelay=750:all=1"))
    #expect(delayed.last == tink)
    #expect(!delayed.joined(separator: " ").contains("-window_title va-speak "))   // barge-in leaves it
}

@Test func releaseToneWaitsForTheMusicLink() {
    // Never before doneToneDelayMS, whatever the route.
    #expect(doneToneStep(elapsedMS: 0, route: "bluetooth") == .wait)
    #expect(doneToneStep(elapsedMS: 299, route: "other") == .wait)
    // Back on music by then: as before, with its 750 ms lead (not toneLeadMS's 1000).
    #expect(doneToneStep(elapsedMS: 300, route: "bluetooth") == .play(leadMS: 750))
    #expect(doneToneStep(elapsedMS: 300, route: "other") == .play(leadMS: 0))
    // Still on the call link: it waits for music, then plays with the lead.
    #expect(doneToneStep(elapsedMS: 300, route: "call") == .wait)
    #expect(doneToneStep(elapsedMS: 999, route: "call") == .wait)
    #expect(doneToneStep(elapsedMS: 350, route: "bluetooth") == .play(leadMS: 750))
    // Never back: at the cap it plays anyway, at once, as it did at 300 ms before.
    #expect(doneToneCapMS == 1000)
    #expect(doneToneStep(elapsedMS: 1000, route: "call") == .play(leadMS: 0))
}

@Test func outputRouteFollowsTheHeadsetLink() {
    #expect(outputRoute(transport: "blue", sampleRate: 16000) == "call")   // the Shokz after a take
    #expect(outputRoute(transport: "blue", sampleRate: 8000) == "call")
    #expect(outputRoute(transport: "blue", sampleRate: 44100) == "bluetooth")
    #expect(outputRoute(transport: "blea", sampleRate: 48000) == "bluetooth")
    #expect(outputRoute(transport: "blue", sampleRate: 0) == "bluetooth")   // rate unread
    #expect(outputRoute(transport: "bltn", sampleRate: 48000) == "other")
    #expect(outputRoute(transport: "usb ", sampleRate: 16000) == "other")   // a USB headset has no call link
    #expect(outputRoute(transport: "", sampleRate: 0) == "other")
}

@Test func newTabIsKeptOnlyForWords() {
    #expect(newTabStep(hasWords: true, opened: true) == .send)
    #expect(newTabStep(hasWords: true, opened: false) == .open)    // --once, or released before the tick
    #expect(newTabStep(hasWords: false, opened: true) == .close)   // short, silent or empty take
    #expect(newTabStep(hasWords: false, opened: false) == .none)
}

@Test func yTakeNamesTheNewTab() {
    #expect(newTabRename("Voice work.") == "/rename Voice work")         // no trailing full stop
    #expect(newTabRename("  Mac bridge fix... ") == "/rename Mac bridge fix")
    #expect(newTabRename("The D-pad fix, part 2") == "/rename The D-pad fix, part 2")
    #expect(newTabRename("What's next?") == "/rename What's next?")
    #expect(newTabRename("\"Voice work.\"") == "/rename Voice work")     // quotes around the whole name
    #expect(newTabRename("#42 fix") == "/rename #42 fix")
    #expect(newTabRename("") == nil)
    #expect(newTabRename(" . ") == nil)
    // A take with no name closes the tab opened at the tick, as one with no words does.
    #expect(newTabStep(hasWords: newTabRename("") != nil, opened: true) == .close)
    #expect(newTabStep(hasWords: newTabRename("Voice work.") != nil, opened: true) == .send)
    #expect(newTabNamedSpeech("/rename Voice work") == "Named Voice work.")
    #expect(newTabNamedSpeech("/rename What's next?") == "Named What's next?")
    // Start's rename cleans the name the same way.
    #expect(slashCommand("Rename to Voice work.") == newTabRename("Voice work."))
}

@Test func newTabOutputIsWorktreeAndTab() {
    let parsed = parseNewTab("%2FUsers%2Fc%2Frepo%2F 4CF7F2AB-CFFD-4281-9E13-149B36F2AD69\n")
    #expect(parsed?.worktree == "%2FUsers%2Fc%2Frepo%2F")
    #expect(parsed?.tab == "4CF7F2AB-CFFD-4281-9E13-149B36F2AD69")
    #expect(parseNewTab("") == nil)
    #expect(parseNewTab("only-one") == nil)
}

@Test func startRecordsLikeA() {
    #expect(!holdCounts(.start, seconds: 0.29))
    #expect(holdCounts(.start, seconds: 0.3))
    #expect(Button(rawValue: "start".uppercased()) == .start)   // --once start
    #expect(quickReply(.start) == nil)
}

@Test func lTapsJumpHoldsCloseAndSendNoReply() {
    #expect(minimumHold(.l) == 2.0)
    #expect(!holdCounts(.l, seconds: 0.2))
    #expect(!holdCounts(.l, seconds: 0.5))   // the old hold time is a tap now
    #expect(quickReply(.l) == nil)
    #expect(decisionData(for: .l, request: PermissionRequest(nonce: "n1", session: "s", text: "t", at: 1, pid: 42, spoken: true)) == nil)
    #expect(Button(rawValue: "l".uppercased()) == .l)
}

@Test func selectTapsUnderHalfASecondAndSendsNoReply() {
    #expect(!holdCounts(.select, seconds: 0.49))   // a tap
    #expect(holdCounts(.select, seconds: 0.5))      // a hold, which does nothing (1 s until 2026-11-13)
    #expect(quickReply(.select) == nil)
    #expect(decisionData(for: .select, request: PermissionRequest(nonce: "n1", session: "s", text: "t", at: 1, pid: 42, spoken: true)) == nil)
}

@Test func selectCyclesThePersonas() {
    let names = ["standard", "plum", "maple"]
    #expect(nextPersona(after: "standard", in: names) == "plum")
    #expect(nextPersona(after: "plum", in: names) == "maple")
    #expect(nextPersona(after: "maple", in: names) == "standard")
    #expect(nextPersona(after: "", in: names) == "standard")
    #expect(nextPersona(after: "gone", in: names) == "standard")   // its file was removed
    #expect(nextPersona(after: "plum", in: []) == "standard")       // va-persona list failed
}

@Test func selectTapCyclesTheFavoriteVoices() {
    let favorites = ["Lauren", "say", "kokoro"]
    #expect(nextVoice(after: "Lauren", in: favorites) == "say")
    #expect(nextVoice(after: "say", in: favorites) == "kokoro")
    #expect(nextVoice(after: "kokoro", in: favorites) == "Lauren")
    #expect(nextVoice(after: "Siren", in: favorites) == "Lauren")                  // not a favorite: the first
    #expect(nextVoice(after: "eXpIbVcVbLo8ZJQDlDnl", in: favorites) == "Lauren")   // a voice ID set by hand
    #expect(nextVoice(after: "", in: favorites) == "Lauren")
    #expect(nextVoice(after: "Lauren", in: ["Lauren"]) == "Lauren")
    #expect(nextVoice(after: "Lauren", in: []) == nil)                             // va-favorite list failed
}

@Test func selectSaysTheNewVoicesName() {
    #expect(voiceNameSpeech("Lauren") == "Lauren")
    #expect(voiceNameSpeech("Siren") == "Siren")
    #expect(voiceNameSpeech("say") == "System voice")
    #expect(voiceNameSpeech("kokoro") == "Kokoro")
    #expect(favoriteArguments(mac: "/m", "current") == ["/m/bin/va-favorite", "current"])
    #expect(favoriteArguments(mac: "/m", "Lauren") == ["/m/bin/va-favorite", "Lauren"])
}

@Test func selectSaysTheNewPersonasName() {
    #expect(personaSpeech("standard") == "Standard")
    #expect(personaSpeech("plum") == "Plum")
    #expect(personaSpeech("maple") == "Maple")
    #expect(personaArguments(mac: "/m", "current") == ["/m/bin/va-persona", "current"])
    #expect(personaArguments(mac: "/m", "plum") == ["/m/bin/va-persona", "plum"])
}

@Test func eachPlainCommandPhraseGivesItsCommand() {
    for phrase in ["Clear.", "clear", "Clear the session.", "Reset.", "RESET"] {
        #expect(slashCommand(phrase) == "/clear", "\(phrase)")
    }
    for phrase in ["Copy.", "Copy that.", "Copy the last response.", "copy, that"] {
        #expect(slashCommand(phrase) == "/copy", "\(phrase)")
    }
    for phrase in ["Restart.", "restart", "Restart Claude.", "Restart the session.", "/restart", "Slash restart."] {
        #expect(slashCommand(phrase) == "/restart", "\(phrase)")
    }
}

@Test(arguments: Agent.allCases) func everyPlainCommandHasPhrasesThatNoOtherShares(agent: Agent) {
    var seen: Set<String> = []
    for plain in plainCommands(agent) {
        #expect(plain.command.hasPrefix("/") && !plain.phrases.isEmpty && !plain.speech.isEmpty)
        for phrase in plain.phrases {
            #expect(slashCommand(phrase, agent: agent) == plain.command, "\(phrase)")   // written as a take would be cleaned
            #expect(seen.insert(phrase).inserted, "\(phrase) is listed twice")
        }
    }
}

@Test func theAgentComesFromVaAgent() {
    #expect(Agent(environment: "copilot") == .copilot)
    for value in ["claude", "", "Copilot", nil] { #expect(Agent(environment: value) == .claude, "\(value ?? "nil")") }
    #expect(Agent.claude.spokenName == "Claude" && Agent.copilot.spokenName == "Copilot")
}

@Test func claudesCommandTableIsUnchanged() {
    #expect(plainCommands(.claude).map(\.command) == ["/clear", "/copy", "/restart",
        "/model sonnet", "/model opus", "/model fable",
        "/effort low", "/effort medium", "/effort high", "/effort xhigh", "/effort max"])
    #expect(plainCommands(.claude)[2].phrases == ["restart", "restart claude", "restart the session"])
    #expect(slashCommand("Opus.") == "/model opus")   // the default agent is Claude
}

@Test func copilotGetsClearCopyRestartRenameAndModelButNoEffort() {
    #expect(plainCommands(.copilot).map(\.command) == ["/clear", "/copy", "/restart",
        "/model gpt-6.1-terra", "/model gpt-6.1-sol"])
    for (phrase, command) in [("Clear.", "/clear"), ("Copy that.", "/copy"), ("Restart Copilot.", "/restart"),
                              ("Restart.", "/restart"), ("Rename to Voice work.", "/rename Voice work")] {
        #expect(slashCommand(phrase, agent: .copilot) == command, "\(phrase)")
    }
    for phrase in ["Opus.", "Switch to Sonnet.", "Effort high.", "Reasoning max.", "Restart Claude."] {
        #expect(slashCommand(phrase, agent: .copilot) == nil, "\(phrase)")
    }
    #expect(slashCommand("Restart Copilot.") == nil)   // Claude's table names Claude
    #expect(slashCommandSpeech("/clear", agent: .copilot) == "Cleared")
    #expect(slashCommandSpeech("/rename Voice work", agent: .copilot) == "Renamed to Voice work")
}

@Test func copilotModelPhrasesTypeCopilotModelIDs() {
    for phrase in ["Terra.", "Model Terra.", "Use Terra.", "Switch to Terra.", "Set the model to Terra.",
                   "Change model to terra", "/model terra"] {
        #expect(slashCommand(phrase, agent: .copilot) == "/model gpt-6.1-terra", "\(phrase)")
    }
    for phrase in ["Sol.", "Model Sol.", "Use Sol.", "Switch to Sol.", "Set model to Sol.", "Slash model sol."] {
        #expect(slashCommand(phrase, agent: .copilot) == "/model gpt-6.1-sol", "\(phrase)")
    }
    #expect(slashCommandSpeech("/model gpt-6.1-terra", agent: .copilot) == "Model: Terra")
    #expect(slashCommandSpeech("/model gpt-6.1-sol", agent: .copilot) == "Model: Sol")
    for text in ["Model.", "Terra 6.1.", "Use Sol for this.", "Opus."] {
        #expect(slashCommand(text, agent: .copilot) == nil, "\(text)")
    }
    for text in ["Terra.", "Switch to Sol."] { #expect(slashCommand(text) == nil, "\(text)") }   // not Claude's
}

@Test func spokenRefusalsNameTheAgent() {
    #expect(closeTabRefusal(status: "busy", agent: .copilot) == "Copilot is still working.")
    #expect(closeTabRefusal(status: "waiting", agent: .copilot) == "Answer the request first.")
    #expect(stillWorkingSpeech == "Claude is still working.")
    #expect(noSessionInTabSpeech(.copilot) == "No Copilot session in this tab.")
    #expect(noClaudeInTabSpeech == "No Claude session in this tab.")
}

@Test func agentWorkingSpeechNamesEachAgent() {
    #expect(agentWorkingSpeech(.claude) == "Claude is still working.")
    #expect(agentWorkingSpeech(.copilot) == "Copilot is still working.")
    for agent in Agent.allCases { #expect(closeTabRefusal(status: "busy", agent: agent) == agentWorkingSpeech(agent)) }
}

@Test func whispersSlashFormsAreTheCommand() {
    #expect(slashCommand("/clear") == "/clear")
    #expect(slashCommand("Slash clear.") == "/clear")
    #expect(slashCommand("slash, copy") == "/copy")
    #expect(slashCommand("/copy.") == "/copy")
    #expect(slashCommand("/rename Voice work") == "/rename Voice work")
    #expect(slashCommand("Slash rename Voice work.") == "/rename Voice work")
}

@Test func modelPhrasesNameTheFamilyAlias() {
    #expect(slashCommand("Opus.") == "/model opus")
    #expect(slashCommand("Switch to Sonnet.") == "/model sonnet")
    #expect(slashCommand("Set the model to Fable.") == "/model fable")
    #expect(slashCommand("/model fable") == "/model fable")
    #expect(slashCommandSpeech("/model opus") == "Model: Opus")
    for text in ["Model.", "Haiku.", "Opus 5.5.", "Use Opus for this."] { #expect(slashCommand(text) == nil, "\(text)") }
}

@Test func effortPhrasesNameClaudeCodesLevels() {
    #expect(slashCommand("Effort low.") == "/effort low")
    #expect(slashCommand("Medium effort.") == "/effort medium")
    #expect(slashCommand("Set effort to high.") == "/effort high")
    #expect(slashCommand("Extra high effort.") == "/effort xhigh")
    #expect(slashCommand("Effort X-high.") == "/effort xhigh")
    #expect(slashCommand("Reasoning max.") == "/effort max")
    #expect(slashCommand("Slash effort maximum.") == "/effort max")
    #expect(slashCommandSpeech("/effort xhigh") == "Effort: extra high")
    for text in ["High.", "Effort.", "Max.", "Effort ultra."] { #expect(slashCommand(text) == nil, "\(text)") }
}

@Test func eachRenamePhraseKeepsTheSpokenName() {
    #expect(slashCommand("Rename Voice work.") == "/rename Voice work")
    #expect(slashCommand("Rename to Voice work.") == "/rename Voice work")
    #expect(slashCommand("Rename this session Voice work.") == "/rename Voice work")
    #expect(slashCommand("Rename this session to Voice work.") == "/rename Voice work")
    #expect(slashCommand("Call this session Voice work.") == "/rename Voice work")
    #expect(slashCommand("rename, to: iOS 26 notes") == "/rename iOS 26 notes")
    #expect(slashCommand("Rename the D-pad fix, part 2") == "/rename the D-pad fix, part 2")
    #expect(slashCommand("Rename what's next?") == "/rename what's next?")
    #expect(slashCommand("Rename today's notes.") == "/rename today's notes")   // "to" only as a word
    #expect(slashCommand("Rename to-do list.") == "/rename to-do list")
    #expect(slashCommand("Rename #42 fix") == "/rename #42 fix")
}

@Test func quotesAroundTheWholeNameAreDropped() {
    #expect(slashCommand("Call this session \"Voice work\".") == "/rename Voice work")
    #expect(slashCommand("Rename this session, \"Voice work.\"") == "/rename Voice work")
    #expect(slashCommand("Rename to “Voice work”") == "/rename Voice work")
    #expect(slashCommand("Rename \"Voice\" work") == "/rename \"Voice\" work")   // not around the whole name
    #expect(slashCommand("Rename \".\"") == nil)
}

@Test func aAndStartAreRefusedOnlyOnADialog() {
    #expect(typingRefusal(status: "waiting") == "Answer the request first.")   // Return would answer it
    #expect(typingRefusal(status: "idle") == nil)
    #expect(typingRefusal(status: "busy") == nil)    // queued until the turn ends
    #expect(typingRefusal(status: "shell") == nil)   // also an idle session with a background shell
    #expect(typingRefusal(status: nil) == nil)
}

@Test func renameWithNoNameAndOtherTextAreNotCommands() {
    for text in ["Rename.", "rename", "Rename to.", "Rename this session.", "Call this session.",
                 "Renamed the file.", "Clear the cache.", "Copy the file to the desktop.",
                 "Please clear.", "Run the tests.", "Slash.", ""] {
        #expect(slashCommand(text) == nil, "\(text)")
    }
}

@Test func eachPastePhraseIsAPasteAndNotACommand() {
    for phrase in ["Paste.", "paste", "Paste that.", "Paste it.", "Paste the clipboard.", "Paste clipboard", "/paste", "Slash paste."] {
        #expect(isPasteCommand(phrase), "\(phrase)")
        #expect(slashCommand(phrase) == nil, "\(phrase)")
    }
    for plain in Agent.allCases.flatMap(plainCommands) { #expect(plain.phrases.isDisjoint(with: pastePhrases)) }
    for text in ["Paste the file into the folder.", "Please paste.", "Copy.", "Based.", ""] {
        #expect(!isPasteCommand(text), "\(text)")
    }
}

@Test func clipboardPromptKeepsTheTextAndItsLines() {
    let reply = "## Summary\n\n| a | b |\n\n```swift\n\tlet x = 1\n```\n- one\n  - nested"
    #expect(clipboardPrompt(reply) == reply)
    #expect(clipboardPrompt("\n  The reply.  \n\n") == "The reply.")
    #expect(clipboardPrompt("one\r\ntwo\rthree") == "one\ntwo\nthree")
    #expect(clipboardPrompt("before\u{1B}[201~after\u{1B}[200~") == "beforeafter")   // would end the paste early
    #expect(clipboardPrompt(" \n\t ") == nil)
    #expect(clipboardPrompt("") == nil)
    #expect(clipboardPrompt(nil) == nil)
}

@Test func eachCloseTabPhraseClosesAndIsNotACommand() {
    for phrase in ["Close tab.", "close this tab", "Close the tab.", "Close session.", "Close this session.",
                   "Close the session", "/close tab", "Slash, close this tab.",
                   "Closed tab.", "Closed this tab.", "Closed the tab.", "Closed session.", "Closed this session.",
                   "Closed the session."] {
        #expect(isCloseTabCommand(phrase), "\(phrase)")
        #expect(slashCommand(phrase) == nil, "\(phrase)")
        #expect(!isPasteCommand(phrase), "\(phrase)")
    }
    for plain in Agent.allCases.flatMap(plainCommands) { #expect(plain.phrases.isDisjoint(with: closeTabPhrases)) }
    #expect(pastePhrases.isDisjoint(with: closeTabPhrases))
    for text in ["Close.", "Closed.", "Close the file.", "Close the tab on the left.", "Please close this tab.",
                 "Clothes tab", "Clear.", ""] {
        #expect(!isCloseTabCommand(text), "\(text)")
    }
}

// The spoken handoff (copy, clear, paste) was removed on 2026-11-15: ops-handoff does it, asked for
// in an ordinary prompt, so "handoff" is no Start command and an A take says it to the session.
@Test func handoffIsNoStartCommand() {
    for phrase in ["Handoff.", "Hand off.", "Hand it off.", "Handover.", "Hand over.", "Do a handoff."] {
        #expect(slashCommand(phrase) == nil, "\(phrase)")
        #expect(!isPasteCommand(phrase) && !isCloseTabCommand(phrase) && voiceSwitch(phrase) == nil, "\(phrase)")
        #expect(openRepoName(phrase) == nil, "\(phrase)")
    }
}

@Test func closeTabIsRefusedDuringATurnAndOnADialog() {
    #expect(closeTabRefusal(status: "busy") == "Claude is still working.")
    #expect(closeTabRefusal(status: "waiting") == "Answer the request first.")
    #expect(closeTabRefusal(status: "idle") == nil)
    #expect(closeTabRefusal(status: "shell") == nil)   // also an idle session with a background shell
    #expect(closeTabRefusal(status: nil) == nil)       // no Claude session in the tab
}

@Test func closedTabSpeechNamesTheTabNowInFront() {
    #expect(closedTabSpeech(next: "Voice work") == "Voice work")
    #expect(closedTabSpeech(next: "voice actions, tab 2") == "voice actions, tab 2")
    #expect(closedTabSpeech(next: nil) == "Closed.")
    #expect(closedTabSpeech(next: "") == "Closed.")
}

@Test func anLHoldsCloseSpeaksOnceItsTickHasPlayed() {
    #expect(closeSpeechDelay(tickLeadMS: 750, sinceTick: 0.2) == 0.55)
    #expect(closeSpeechDelay(tickLeadMS: 750, sinceTick: 1.0) == 0)   // the close's lookups took longer
    #expect(closeSpeechDelay(tickLeadMS: 0, sinceTick: 0) == 0)       // the speakers and the call link: no lead
}

@Test func voiceOnAndOffFlipTheSwitchAndAreNotOtherCommands() {
    for phrase in ["Voice on.", "voice on", "Voice-on.", "Voices on.", "Voice one.", "/voice on", "Slash voice on.",
                   "Turn voice on.", "Turn on voice.", "Turn on the voice.", "Voice on for every tab.",
                   "Voice on everywhere.", "Voice on for all tabs.", "Voice mode on."] {
        #expect(voiceSwitch(phrase) == true, "\(phrase)")
        #expect(slashCommand(phrase) == nil, "\(phrase)")
        #expect(!isPasteCommand(phrase) && !isCloseTabCommand(phrase), "\(phrase)")
    }
    for phrase in ["Voice off.", "voice off", "Voice-off.", "Voices off.", "Voice of.", "/voice off", "Slash, voice off.",
                   "Turn voice off.", "Turn off voice.", "Turn off the voice.", "Voice off everywhere.",
                   "Voice off for every tab.", "All voice off.", "Voice mode off."] {
        #expect(voiceSwitch(phrase) == false, "\(phrase)")
        #expect(slashCommand(phrase) == nil, "\(phrase)")
        #expect(!isPasteCommand(phrase) && !isCloseTabCommand(phrase), "\(phrase)")
    }
    #expect(voiceOnPhrases.isDisjoint(with: voiceOffPhrases))
    for plain in Agent.allCases.flatMap(plainCommands) {
        #expect(plain.phrases.isDisjoint(with: voiceOnPhrases) && plain.phrases.isDisjoint(with: voiceOffPhrases))
    }
    for text in ["Voice.", "Voice on the left tab.", "Turn the voice on in this tab please.", "Voice off the record.",
                 "Clear.", "Paste.", ""] {
        #expect(voiceSwitch(text) == nil, "\(text)")
    }
}

@Test func voiceSwitchRunsVaVoiceAndConfirms() {
    #expect(voiceSwitchArguments(mac: "/m", on: true) == ["/m/bin/va-voice", "on"])
    #expect(voiceSwitchArguments(mac: "/m", on: false) == ["/m/bin/va-voice", "off"])
    #expect(voiceSwitchSpeech(on: true) == "Voice on for every tab.")
    #expect(voiceSwitchSpeech(on: false) == "Voice off.")
}

@Test func theStateLineSaysEachStatusAndHowLong() {
    let now = 1_794_583_000.0
    #expect(stateLine(status: "busy", activeAt: now - 4 * 60 - 59, now: now) == "Working, for 4 minutes.")
    #expect(stateLine(status: "idle", activeAt: now - 60, now: now) == "Idle, for 1 minute.")
    #expect(stateLine(status: "idle", activeAt: now - 190 * 60, now: now) == "Idle, for 190 minutes.")
    #expect(stateLine(status: "waiting", activeAt: now - 59, now: now)
            == "Waiting on a dialog in the terminal, for under a minute.")
    #expect(stateLine(status: "shell", activeAt: now - 600, now: now) == "Running a shell command, for 10 minutes.")
    // A clock a little behind the session file's is no time at all.
    #expect(stateLine(status: "busy", activeAt: now + 2, now: now) == "Working, for under a minute.")
}

@Test func theStateLineWithoutATimeOrAStatus() {
    // Copilot's sessions have a status but no time.
    #expect(stateLine(status: "busy", activeAt: nil, now: 0) == "Working.")
    #expect(stateLine(status: "idle", activeAt: nil, now: 0) == "Idle.")
    #expect(stateLine(status: nil, activeAt: 5, now: 100) == "No status.")
    #expect(stateLine(status: "compacting", activeAt: nil, now: 0) == "Status compacting.")
}

@Test func theStatusLineIsSaidInTheSetVoiceAndBothHaveTheTakeEndLead() {
    #expect(statusPromptArguments(mac: "/m")
            == ["VA_EXTRA_LEAD_MS=\(silentTakeExtraLeadMS)", "/m/bin/va-speak", "short", "Checking status."])
    // The sentence: the summaries' voice, no session (not saved for replay), the same extra lead.
    #expect(statusSentenceArguments(mac: "/m", text: "Done.")
            == ["VA_EXTRA_LEAD_MS=\(silentTakeExtraLeadMS)", "/m/bin/va-speak", "summary", "Done."])
}

@Test func theStatusSaysTheSentenceOrElseTheStateLine() {
    #expect(statusArguments(mac: "/m", transcript: "/h/t.jsonl", state: "Idle, for 1 minute.")
            == ["/m/bin/va-status", "/h/t.jsonl", "Idle, for 1 minute."])
    let state = "Working, for 4 minutes."
    #expect(statusSpeech("Still working, running the `unit tests`.\n", state: state) == "Still working, running the unit tests.")
    #expect(statusSpeech("Done: the tone is live.\nNothing needs you.", state: state) == "Done: the tone is live. Nothing needs you.")
    #expect(statusSpeech(nil, state: state) == state)
    #expect(statusSpeech(" \n", state: state) == state)
    // The queue waits out va-status's 15 s call, then only the usual hold.
    #expect(statusHoldSeconds > 15 && queueHoldSeconds < statusHoldSeconds)
}

@Test func commandSpeechConfirmsWhatWasTyped() {
    #expect(slashCommandSpeech("/clear") == "Cleared")
    #expect(slashCommandSpeech("/copy") == "Copied")
    #expect(slashCommandSpeech("/restart") == "Restarting")
    #expect(slashCommandSpeech("/rename Voice work") == "Renamed to Voice work")
    #expect(notACommandSpeech("Run the tests.") == "Not a command: Run the tests.")
}

/// Supacode's main worktrees on 2026-11-15 (`supacode worktree list --status main`), in its order.
let repoWorktrees = ["ai-ops", "arch-install", "life-ops", "dotfiles", "garden-app", "voice-actions"].map {
    "%2FUsers%2Fuser%2Fdev%2Fpersonal%2F\($0)%2F"
}
func repoWorktree(_ folder: String) -> String { repoWorktrees.first { worktreeFolder($0) == folder }! }
func openedRepo(_ take: String) -> RepoMatch? { openRepoName(take).map { matchRepo($0, worktrees: repoWorktrees) } }

@Test func openAndGoToNameARepo() {
    #expect(openRepoName("Open arch-install.") == "archinstall")
    #expect(openRepoName("go to Arch Install") == "archinstall")
    #expect(openRepoName("Go-to, AI ops!") == "aiops")
    #expect(openRepoName("OpenGarden App.") == "gardenapp")   // Whisper joins the words
    #expect(openRepoName("Open.") == "")
    for text in ["Switch to Sonnet.", "Clear.", "Paste.", "Close tab.", "Voice on.", "Rename to open things.",
                 "Please open arch install.", ""] {
        #expect(openRepoName(text) == nil, "\(text)")
    }
    // No other Start phrase is an open phrase, and "switch to sonnet" stays the model command.
    let others = Agent.allCases.flatMap(plainCommands).flatMap(\.phrases) + pastePhrases + closeTabPhrases
        + voiceOnPhrases + voiceOffPhrases
    for phrase in others { #expect(openRepoName(phrase) == nil, "\(phrase)") }
    #expect(slashCommand("Switch to Sonnet.") == "/model sonnet")
}

@Test func openChatOpensAChatTabAndIsNoOtherCommand() {
    for phrase in ["Open chat.", "open chat", "Open Chat!", "Open, chat.", "OpenChat.", "Open a chat.", "Open the chat.",
                   "Open a new chat.", "Open new chat.", "Open Mac chat.", "New chat.", "A new chat.", "New Mac chat.",
                   "Start chat.", "Start a chat.", "Start a new chat.", "Start new chat.", "Start Mac chat.",
                   "/open chat"] {
        #expect(isOpenChatCommand(phrase), "\(phrase)")
        #expect(slashCommand(phrase) == nil, "\(phrase)")
        #expect(!isPasteCommand(phrase) && !isCloseTabCommand(phrase) && voiceSwitch(phrase) == nil, "\(phrase)")
    }
    for text in ["Open.", "Chat.", "Open chatter.", "Open the chat app please.", "Go to chat.", "Close chat.",
                 "Open arch install.", "Clear.", "Paste.", ""] {
        #expect(!isOpenChatCommand(text), "\(text)")
    }
    // No other Start table holds a chat phrase.
    let others = Agent.allCases.flatMap(plainCommands).flatMap(\.phrases) + pastePhrases + closeTabPhrases
        + voiceOnPhrases + voiceOffPhrases
    #expect(openChatPhrases.isDisjoint(with: others))
    // The listener checks it before "open <repo>", which would take "open chat" as a repo named chat;
    // "go to chat" still names that repo, and "open <repo>" is unchanged.
    #expect(openRepoName("Open chat.") == "chat")
    #expect(openRepoName("Go to chat.") == "chat")
    #expect(!isOpenChatCommand("Open arch install.") && openedRepo("Open arch install.") == .match(repoWorktree("arch-install")))
    #expect(openChatArguments(mac: "/m") == ["/m/bin/va-new", "--chat"])
    #expect(chatOpenedSpeech == "Chat opened.")
}

@Test func openTalkOpensATalkTabAndIsNoOtherCommand() {
    // specs/talk-mode.md, step 9: "open a new talk tab" and close variants.
    for phrase in ["Open a new talk tab.", "open a new talk tab", "Open new talk tab.", "Open a talk tab.", "Open talk tab!",
                   "Open the talk tab.", "Open, talk tab.", "OpenTalk tab.", "Open talk mode.", "Open a talk.",
                   "Open a new talk.", "Start a new talk tab.", "Start a talk tab.", "Start talk mode.", "Start a talk.",
                   "New talk tab.", "A new talk tab.", "Talk tab.", "Talk mode.", "/open a new talk tab"] {
        #expect(isOpenTalkCommand(phrase), "\(phrase)")
        #expect(!isOpenChatCommand(phrase), "\(phrase)")
        #expect(slashCommand(phrase) == nil, "\(phrase)")
        #expect(!isPasteCommand(phrase) && !isCloseTabCommand(phrase) && voiceSwitch(phrase) == nil, "\(phrase)")
    }
    for text in ["Talk.", "Open.", "Let's talk about the tab.", "Open a new tab.", "Go to talk tab.", "Close talk tab.",
                 "Open chat.", "Open arch install.", "Talk to me.", ""] {
        #expect(!isOpenTalkCommand(text), "\(text)")
    }
    // No other Start table holds a talk phrase, the chat's included.
    let others = Agent.allCases.flatMap(plainCommands).flatMap(\.phrases) + pastePhrases + closeTabPhrases
        + voiceOnPhrases + voiceOffPhrases + Array(openChatPhrases)
    #expect(openTalkPhrases.isDisjoint(with: others))
    // "go to talk tab" still names a repo, as "go to chat" does.
    #expect(openRepoName("Go to talk tab.") == "talktab")
    #expect(openTalkArguments(mac: "/m") == ["/m/bin/va-new", "--talk"])
    #expect(talkOpenedSpeech == "Talk tab opened.")
    #expect(openTalkFailedSpeech == "Couldn't open a talk tab.")
}

@Test func openTalkSaysWhatVaNewsExitMeans() {
    // Decision 10 (Curtis, 2026-11-18, 11:51): va-new --talk exits 3 with no launcher of ours set up.
    #expect(openTalkSpeech(status: 0) == "Talk tab opened.")
    #expect(talkNotSetUpExit == 3)
    #expect(openTalkSpeech(status: 3) == "Talk isn't set up.")
    for status: Int32 in [1, 2, 4, 127] { #expect(openTalkSpeech(status: status) == "Couldn't open a talk tab.", "\(status)") }
}

@Test func eachRepoOpensFromItsNameAndItsMisheardForms() {
    let forms: [String: [String]] = [
        // Heard: mac/run/listener.log, 2026-11-15 ("AIOps", "AI ops", "voice actions").
        // say -o and whisper-cli, made up (2026-11-15): Samantha and Daniel, plain and with the repo hints.
        // Phone-style: made up, as a transcriber with no hints might write them.
        "ai-ops": ["Open AIOps.", "Go to AI ops.",
                   "Open IOPS.", "open ai ops.",
                   "Open A.I. ops.", "Open AI-Ops.", "Open ops."],
        "arch-install": ["Open arch install.", "Go to ArchInstall.", "Go to orch install.", "Go to arch-install.",
                         "open arc install.", "Open Arch In Stall.", "Go to ark and stall.", "Open arch install repo."],
        "life-ops": ["Open Life Ops.", "Open LifeOps.", "Go to life ops.",
                     "Open life hops.", "Go to Life Ups."],
        "dotfiles": ["Open Dot Files.", "Go to dot files.",
                     "Open dock files.", "Go to Dotfile.", "Open dot flies."],
        "garden-app": ["OpenGarden App.", "Opengordon app.", "Go to GardenAP.", "Go to gardenapp.",
                       "Open garden up.", "Go to Garden A.P.", "Open golden app."],
        "voice-actions": ["Open voice actions.", "Go to Voice Actions.",
                          "Open voice action.", "Go to voice-actions."],
    ]
    for (folder, takes) in forms {
        for take in takes { #expect(openedRepo(take) == .match(repoWorktree(folder)), "\(take)") }
    }
}

@Test func aNameNoRepoIsCloseToOrTwoAreAboutAsCloseToSaysTheList() {
    for take in ["Open the settings.", "Go to the next tab.", "Open.", "Open it.", "Open AI.", "Go to Sonnet."] {
        #expect(openedRepo(take) == .miss, "\(take)")
    }
    #expect(openedRepo("Open life files.") == .tie)    // life ops 0.56, dotfiles 0.56
    #expect(openedRepo("Go to eye ops.") == .tie)   // life ops 0.57, ai ops 0.5
    #expect(openedRepo("Open DW.") == .miss)
    #expect(matchRepo("aiops", worktrees: []) == .miss)
    #expect(matchRepo("aiops", worktrees: [repoWorktree("ai-ops")]) == .match(repoWorktree("ai-ops")))
    #expect(knownReposSpeech(repoWorktrees) == "I know ai ops, arch install, life ops, dotfiles, garden app, voice actions.")
}

@Test func repoSimilarityIsOneMinusTheEditDistanceOverTheLongerName() {
    #expect(repoSimilarity("archinstall", "archinstall") == 1)
    #expect(repoSimilarity("", "") == 1)
    #expect(repoSimilarity("", "abc") == 0)
    #expect(repoSimilarity("iops", "aiops") == 0.8)
    #expect(abs(repoSimilarity("arkandstall", "archinstall") - 7.0 / 11) < 1e-9)   // the farthest made-up form that matches
}

@Test func openingARepoFocusesItsWorktreeAndSaysItsName() {
    let id = repoWorktree("arch-install")
    #expect(openRepoArguments(id) == ["supacode", "worktree", "focus", "--worktree", id])
    #expect(repoListArguments == ["supacode", "worktree", "list", "--status", "main"])
    #expect(parseWorktreeList("a%2F\n\n b%2F \n") == ["a%2F", "b%2F"])
    #expect(parseWorktreeList("") == [])
    #expect(openedRepoSpeech(id) == "Opened arch install.")
    #expect(openRepoFailedSpeech(id) == "Couldn't open arch install.")
}

@Test func theRepoNamesJoinWhispersHintsButNotTheCasingFix() {
    #expect(hintNames(vocabulary: ["Claude", "Supacode"], worktrees: Array(repoWorktrees.prefix(2)))
        == ["Claude", "Supacode", "ai ops", "arch install"])
    #expect(hintNames(vocabulary: ["Voice Actions"], worktrees: [repoWorktree("voice-actions")]) == ["Voice Actions"])
    #expect(hintNames(vocabulary: [], worktrees: []) == [])
    #expect(whisperPrompt(hintNames(vocabulary: ["Claude"], worktrees: [repoWorktree("garden-app")]))
        == "We talk about Claude, garden app, and Claude, garden app.")
}
