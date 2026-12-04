import Foundation

public enum Button: String, CaseIterable, Sendable {
    case a = "A", b = "B", x = "X", y = "Y", start = "START", l = "L", r = "R", select = "SELECT"
}

/// The agent in the Supacode tabs, one per machine (VA_AGENT in config.sh): Claude Code, or GitHub
/// Copilot CLI. It decides the spoken name, Start's command table and where live sessions are read.
public enum Agent: String, CaseIterable, Sendable {
    case claude, copilot

    /// VA_AGENT's value; anything but "copilot" (unset included) is Claude Code.
    public init(environment value: String?) { self = value == "copilot" ? .copilot : .claude }

    /// How the agent is named aloud.
    public var spokenName: String { self == .copilot ? "Copilot" : "Claude" }
}

/// How long a button must be held before the press counts; a release before it is a tap (TapRun). A,
/// Y and Start record, and for them it is only the shortest take kept: recording starts at the press.
/// Every other hold is half a second (Curtis, 2026-11-13: one time for all, after R's second felt
/// slow; taps in listener.log ran 0.15 s typical, 0.26 s the longest): R accepts the suggested reply
/// in the tab in front, B allows a permission request, X denies one (with none, B and X send a quick
/// reply). L is the one exception, at 2 s: its hold closes the tab in front, and since coordinator
/// tabs own their workers a close by accident costs too much (Curtis, 2026-11-16, 18:37; 0.5 s from
/// 2026-11-13 until then). A release before it is a tap, which jumps. Select has only taps: one is
/// the next persona (nextPersona), two the next voice (nextVoice); a longer hold does nothing (held
/// 3 s, the controller starts Bluetooth pairing).
public func minimumHold(_ button: Button) -> Double {
    switch button {
    case .a, .y, .start: return 0.3
    case .r, .b, .x, .select: return 0.5
    case .l: return 2.0
    }
}

/// The persona after `current` among `names` (bin/va-persona list: standard, then each file in
/// personas/, then in personas/local/, in order), wrapping; an unknown or empty one goes to the first, and with no names, standard.
public func nextPersona(after current: String, in names: [String]) -> String {
    guard !names.isEmpty else { return "standard" }
    guard let index = names.firstIndex(of: current) else { return names[0] }
    return names[(index + 1) % names.count]
}

/// What a Select tap says once it has switched, in the persona's voice: its name ("Sunny").
public func personaSpeech(_ name: String) -> String { name.prefix(1).uppercased() + name.dropFirst() }

/// bin/va-persona: `current` prints the persona as config.sh resolves it, `list` the names, one per
/// line; a name switches to it.
public func personaArguments(mac: String, _ command: String) -> [String] { ["\(mac)/bin/va-persona", command] }
public let personaSwitchFailedSpeech = "Couldn't switch the persona."

/// A Select double tap: the voice after `current` among the favorites (VA_VOICE_FAVORITES in
/// config.sh, from bin/va-favorite list: ElevenLabs voice names, `say` and `kokoro`), wrapping. A
/// current voice not in the list goes to the first; with no favorites, nil.
public func nextVoice(after current: String, in favorites: [String]) -> String? {
    guard !favorites.isEmpty else { return nil }
    guard let index = favorites.firstIndex(of: current) else { return favorites[0] }
    return favorites[(index + 1) % favorites.count]
}

/// What a Select double tap says once it has switched, in the new voice: the ElevenLabs voice's
/// name, "System voice" for `say`, "Kokoro" for `kokoro`.
public func voiceNameSpeech(_ name: String) -> String {
    switch name {
    case "say": return "System voice"
    case "kokoro": return "Kokoro"
    default: return name
    }
}

/// bin/va-favorite: `current` prints the voice now speaking, `list` the favorites, one per line; a
/// name switches to it.
public func favoriteArguments(mac: String, _ command: String) -> [String] { ["\(mac)/bin/va-favorite", command] }
public let voiceChangeFailedSpeech = "Couldn't change the voice."

public func holdCounts(_ button: Button, seconds: Double) -> Bool {
    seconds >= minimumHold(button)
}

/// Start is tapped, not held: held 8 s it turns the controller off. One tap starts a command take,
/// the next ends it, and a take still recording after `startMaxTake` seconds (from the first tap,
/// so about 14 s of speech after a Bluetooth tick) ends by itself. The exact commands ("rename this
/// session to <name>") take 2 to 4 s, but the router takes ordinary sentences
/// (specs/start-router-actions.md): 10 s until 2026-11-19, when 5 of 175 Start takes had hit it and
/// a routed "take me to the Orchestrator tab, if one doesn't exist, then create one" ran 9.38 s
/// (Curtis). A take shorter than minimumHold(.start) is dropped, as a short A hold is.
public let startMaxTake = 15.0

public enum StartTap: Equatable, Sendable {
    case begin, finish, ignore
    /// The second tap of a Start take va-record lost mid-take: that take is already over.
    case endsLostTake
}

/// Whether the recorder can tap the input node with its output format: one with sound, matching the
/// hardware's rate and channels. installTap raises an exception on a mismatch, which ends the
/// listener, so the take fails ("Can't record.") instead.
public func tapFormatUsable(sampleRate: Double, channels: UInt32, hardwareRate: Double, hardwareChannels: UInt32) -> Bool {
    sampleRate > 0 && channels > 0 && sampleRate == hardwareRate && channels == hardwareChannels
}

/// What a Start tap does, given the button recording now (if any) and whether a take is being delivered.
/// `sinceLostTake` is the time since the start of a Start take that va-record lost mid-take ("Can't
/// record." said at once), when no tap has come since: the first tap after it is that take's second
/// tap and does nothing, unless startMaxTake has passed, when the take would have ended by itself and
/// the tap begins a new one.
public func startTap(recording: Button?, delivering: Bool, sinceLostTake: Double? = nil) -> StartTap {
    if recording == .start { return .finish }
    if recording == nil, let since = sinceLostTake, since < startMaxTake { return .endsLostTake }
    return recording == nil && !delivering ? .begin : .ignore
}

/// Whether an X press drops the take under way: one while A, Y or Start records drops it at once, at
/// the press, with no hold, so a take said wrong can be started over (Curtis, 2026-11-15, as on the
/// phone; `specs/archive/button-remap.md` step 8). That press then does nothing else: its hold neither denies
/// nor types X's quick reply, and its tap doesn't count. With nothing recording, X is as before.
/// Mac mode only: in desk chat mode X is pause and rewind alone, turned down during a take, and Y
/// held is the cancel (specs/chat-bindings.md, decisions 5 and 20).
public func xDropsTake(recording: Button?, mode: DeskMode = .mac) -> Bool {
    guard mode == .mac else { return false }
    switch recording {
    case .a, .y, .start: return true
    case .b, .x, .l, .r, .select, nil: return false
    }
}

/// Whether an X press drops A's kept parts too (specs/multi-segment-prompts.md, decision 14): one
/// while an A part records with a draft open. The part is dropped as xDropsTake drops any take; with
/// no draft open (the first part recording), only that part goes, and so does a plain take
/// (hold-to-send) with parts left over from parts mode, which stay kept. Between parts nothing
/// records and X is as before.
public func xDropsDraft(recording: Button?, draftOpen: Bool, take: ATake) -> Bool {
    recording == .a && draftOpen && take != .plain
}

/// A single Y tap, once doubleTapWindow has passed with no second Y press (specs/parts-listen-between.md,
/// decision 1, Curtis, 2026-11-19): with A's parts kept (`draftOpen`) it cancels them, with the nothing
/// tone; with none it does nothing, as a lone Y tap always has. An A press inside the window settles
/// it first (TakeTapRun's `settle`, decision 12), since once A records the tap would be lost.
public enum YTapAction: String, Equatable, Sendable {
    case cancelDraft = "cancel draft", nothing
}

public func yTapAction(draftOpen: Bool) -> YTapAction { draftOpen ? .cancelDraft : .nothing }

/// What a press that starts a take does to speech as va-record launches (specs/parts-listen-between.md,
/// decisions 3, 7 and 10): `.stop` stops all of it and cancels a pause, as every A, Y and Start press
/// did; `.keepPause` pauses a summary or replay that is playing (as an X tap does) and keeps one that
/// is paused, stopping only other speech, so B resumes it and X steps it back between A's parts.
public enum PressSpeech: String, Equatable, Sendable {
    case stop
    case keepPause = "kept pause"
}

/// An A press in A's `parts` mode (`.opensDraft` or `.segment`, a tap's press too, since it can't be
/// told yet, decision 10) keeps the pause; a plain take (hold-to-send) stops speech as before
/// (decision 4).
public func aPressSpeech(_ take: ATake) -> PressSpeech { take == .plain ? .stop : .keepPause }

/// The phone's `stop`, posted at a press in Mac mode (decision 9): with `button` A and the Mac's own A
/// mode `parts`, the pause is kept, as at the desk; any other button, an older phone's `stop` with
/// none, or hold-to-send stops speech as before.
public func remoteStopSpeech(button: Button?, mode: AMode) -> PressSpeech {
    button == .a && mode == .parts ? .keepPause : .stop
}

/// The speech processes to stop (`matching`, from `pgrep -f speechProcessPattern`) when a press keeps
/// a pause (decision 7): all but those in `sparing` and their descendants by `parents`
/// (parseParents). `sparing` holds the va-speak being paused (run/playing.json's pid), the download
/// a pause already made still waits on (run/paused.json's `download_pid`: the paused va-speak itself
/// for a stream), and a playing replay's `--download-pid` (replayDownloadPid), so a resume can follow
/// the download to its end. With nothing spared, all of them.
public func speechPidsToStop(matching: [Int], parents: [Int: Int], sparing: Set<Int>) -> [Int] {
    guard !sparing.isEmpty else { return matching }
    return matching.filter { pid in
        var current: Int? = pid
        var steps = 0
        while let p = current, steps < 64 {   // a bounded walk: a cycle in a racing ps read ends it
            if sparing.contains(p) { return false }
            current = parents[p]
            steps += 1
        }
        return true
    }
}

/// The `--download-pid` a va-speak replay follows (a resume of a summary whose download still ran),
/// from its command line (`ps -o command=`, which ends with a newline), or nil.
public func replayDownloadPid(command: String) -> Int? {
    let words = command.split(whereSeparator: \.isWhitespace)
    guard let at = words.firstIndex(of: "--download-pid"), at + 1 < words.count else { return nil }
    return Int(words[at + 1])
}

/// A short A take (a tap) with no draft open at its release ends the pause its press kept
/// (decision 10): a lone A tap with nothing kept, or the first tap of A's double tap, stops speech
/// and cancels a pause as its press did before 2026-11-19. With parts kept the tap is the send,
/// which ends it (`draftSendTapped`), or the status, which keeps it. A hold-to-send press (`take`
/// `.plain`) already stopped speech at the press, so its tap does nothing more: that mode stays as
/// it was (landing review, 2026-11-19).
public func aTapEndsPause(take: ATake, draftOpen: Bool) -> Bool { take != .plain && !draftOpen }

/// Turns whisper-cli's output into one line of text. The output starts with an empty line and a
/// leading space; bracketed tags such as [BLANK_AUDIO] are not speech.
public func cleanTranscript(_ raw: String) -> String {
    let joined = raw.split(whereSeparator: \.isNewline)
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
        .joined(separator: " ")
    let withoutTags = joined.replacingOccurrences(of: #"\[[^\]]*\]|\([^)]*\)"#, with: " ", options: .regularExpression)
    let text = withoutTags.split(separator: " ").joined(separator: " ")
    // Whisper returns stray punctuation such as "-" for a take with no words.
    guard text.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
    let words = text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " }
    return silencePhrases.contains(words) ? "" : text
}

/// What Whisper returns for a take with no speech in it. As a whole prompt, none of these is worth sending.
public let silencePhrases: Set<String> = ["you", "thank you", "thanks for watching"]

/// A take whose average level (RMS) is below this is silence. Whisper invents words for silence
/// ("Thank you."), so such a take is never transcribed. The average is used, not the loudest sample:
/// the recording tick or a click is loud for an instant and barely moves the average.
public let silenceLevelDB = -50.0

/// A level from 0 to 1 in decibels, to one decimal place.
public func levelDB(_ level: Float) -> Double {
    level > 0 ? (20 * log10(Double(level)) * 10).rounded() / 10 : -120
}

public func isSilent(level: Float) -> Bool { levelDB(level) < silenceLevelDB }

/// Whether a buffer from the microphone shows a live link. A Bluetooth headset's link starts in
/// bursts: on the Shokz (2026-11-11) a little sound at 0.26 s, then exact zeros until 1.3 s, and
/// gaps until about 1.6 s. A live microphone gives almost no exact zeros, even in a quiet room
/// (0 to 0.3 % in 64 ms windows). The first buffer under 1 % is logged as `live_ms`: when sound
/// first came through. In silence the Shokz send zeros even with the link up, so it doesn't time the tick.
public func micIsLive(_ samples: [Float]) -> Bool {
    guard !samples.isEmpty else { return false }
    let zeros = samples.reduce(0) { $1 == 0 ? $0 + 1 : $0 }
    return Double(zeros) < 0.01 * Double(samples.count)
}

/// CoreAudio's transport types for Bluetooth inputs (kAudioDeviceTransportTypeBluetooth, ...LE).
public let bluetoothTransports: Set<String> = ["blue", "blea"]

/// The latest the recording tick plays, in milliseconds after va-record's `started` line, for the
/// default input's CoreAudio transport type (a four-character code: "blue", "bltn" built-in, "usb ",
/// "grup" aggregate, ...). Since 2026-11-12 it plays sooner when va-record's `audio` line comes first
/// (tickDue, tickAudioMarginMS in Recording.swift); this delay is for an input that sends only exact
/// zeros until then (a link that is slow or never comes up, a gated studio mic in silence). With a sound held
/// through the press (2026-11-11), the Shokz link came up 0.30 to 0.83 s after it, once 1.09 s, and
/// the built-in mic 0.19 to 0.28 s. On Bluetooth the tick plays over the same link, so it waits
/// until the link is up, or it could be cut off. At 1.1 s from the press Curtis missed a tick
/// (2026-11-12), so 1.3 s from the engine's start; ticks were still missed now and then at 1.3 s on
/// A and Start (2026-11-12), so 1.6 s, about half a second past the slowest link measured.
public func tickDelayMS(transport: String) -> Int {
    bluetoothTransports.contains(transport) ? 1600 : 200
}

/// Where speech is about to play, for va-speak's lead (VA_LEAD_<route>_MS in config.sh), from the
/// default output's transport type and nominal sample rate: "call" for a Bluetooth headset still on
/// its call link (16 kHz or lower), "bluetooth" for one on its music link, "other" for the rest.
/// Measured 2026-11-12 with a tone looped back to the MacBook mic: the speakers 339 to 369 ms from
/// launching ffplay; the Shokz on music 677 to 1210 ms, about 0.35 s more; the Shokz right after a
/// take played at call quality, 375 to 385 ms, until they left the call link about 2.2 s after the
/// mic closed, with 0.4 to 0.5 s of silence in between.
public func outputRoute(transport: String, sampleRate: Double) -> String {
    guard bluetoothTransports.contains(transport) else { return "other" }
    return sampleRate > 0 && sampleRate <= 16000 ? "call" : "bluetooth"
}

/// Silence before a tone (the ticks, L's empty tone), by `outputRoute`. A headset idle on its music
/// link drops the start of what plays, as it does speech's (VA_LEAD_BLUETOOTH_MS, 500 in config.sh):
/// L's tone was missed now and then with none (2026-11-12), so 750, speech's lead and a margin; the L
/// hold's close tick was still missed now and then at 750 (Curtis, 2026-11-13), and the Shokz on music
/// were measured up to about 0.85 s slower than the speakers, so 1000. The call link is already
/// running (a take has the mic open), and the speakers start at once. The release tone has its own
/// lead, `doneToneStep`'s.
public func toneLeadMS(route: String) -> Int { route == "bluetooth" ? 1000 : 0 }

/// How long after the recorder has exited the release tone plays at the earliest. Started as the mic
/// closed, on the Shokz it was heard 2 times in 5; started 0.3 s after va-record exited, 5 in 5
/// (2026-11-12).
public let doneToneDelayMS = 300
/// How long the release tone waits for a headset still on its call link, from va-record's exit.
public let doneToneCapMS = 1000

/// What the release tone does now, polled from `doneToneDelayMS` after va-record's exit (`elapsedMS`)
/// with the output's route. The Shokz leave their call link for music about 200 to 350 ms after the
/// exit (360 takes in listener.log, 2026-11-13), and about 1 in 7 were still on it at 300 ms: a tone
/// played then, at once, went out on a link that closed under it, and Curtis didn't hear it. So it
/// waits while the route is "call", up to `doneToneCapMS`, then plays anyway, at once, as before. On
/// the music link it has 750 ms of silence first, heard 5 in 5 (2026-11-12): the link has just come
/// up, so it isn't idle as `toneLeadMS`'s 1000 is for.
public enum DoneToneStep: Equatable {
    case wait
    case play(leadMS: Int)
}

public func doneToneStep(elapsedMS: Int, route: String) -> DoneToneStep {
    if elapsedMS < doneToneDelayMS { return .wait }
    if route == "call", elapsedMS < doneToneCapMS { return .wait }
    return .play(leadMS: route == "bluetooth" ? 750 : 0)
}

/// The command that plays a tone: afplay with no lead, or ffplay with the lead as silence before the
/// sound, so the headset's link is up when it starts. Its window title isn't va-speak's, so the
/// listener's barge-in (speechProcessPattern) doesn't stop it.
public func toneArguments(sound: String, leadMS: Int, ffplay: String) -> [String] {
    guard leadMS > 0 else { return ["afplay", sound] }
    return [ffplay, "-nodisp", "-autoexit", "-loglevel", "error", "-window_title", "va-tone",
            "-af", "adelay=\(leadMS):all=1", "-i", sound]
}

/// The listener's replies go through mac/bin/va-speak as short speech (VA_VOICE_SHORT in config.sh).
/// A summary with a session saves its audio for replay, and deletes the `waiting` files once it has
/// played to the end. `extraLeadMS` adds silence before it (VA_EXTRA_LEAD_MS, set through
/// /usr/bin/env, which the listener runs every command with). `intro` is said before a summary with a
/// session and isn't saved with it (a landing's tab name). `voice` is an ElevenLabs voice by name for
/// this speech only (VA_SPEAK_VOICE, set the same way). `spokenMark` is a permission request's
/// pending file, which va-speak marks spoken as it plays it, or in Mac mode once the phone starts
/// saying it (VA_SPEAK_SPOKEN_MARK, set the same way; in every mode since specs/controller-lock.md,
/// in Mac mode only before, specs/archive/mac-bridge.md).
/// `uncached` keeps a short line out of the short-speech cache (VA_SPEAK_UNCACHED=1, set the same
/// way): chat mode's lines that name a conversation, which is private and may be deleted
/// (specs/desk-chat-mode.md, decision 6).
public func speakArguments(mac: String, text: String, kind: String = "short", session: String? = nil,
                           intro: String? = nil, waiting: [String] = [], extraLeadMS: Int = 0,
                           voice: String? = nil, spokenMark: String? = nil, uncached: Bool = false) -> [String] {
    var arguments = (extraLeadMS > 0 ? ["VA_EXTRA_LEAD_MS=\(extraLeadMS)"] : []) + (voice.map { ["VA_SPEAK_VOICE=\($0)"] } ?? [])
        + (spokenMark.map { ["VA_SPEAK_SPOKEN_MARK=\($0)"] } ?? []) + (uncached ? ["VA_SPEAK_UNCACHED=1"] : [])
        + ["\(mac)/bin/va-speak", kind, text]
    if let session {
        arguments.append(session)
        if let intro, !intro.isEmpty { arguments += ["--intro", intro] }
        if !waiting.isEmpty { arguments += ["--waiting"] + waiting }
    }
    return arguments
}

/// Plays a session's last saved summary again (run/tmp/<session>/last.*). va-speak exits 1 when none is
/// saved. `waiting`: the run/waiting/ files that are that summary (savedWaiting), deleted once it has
/// played to the end.
public func replayArguments(mac: String, session: String, waiting: [String] = []) -> [String] {
    ["\(mac)/bin/va-speak", "replay", session] + (waiting.isEmpty ? [] : ["--waiting"] + waiting)
}

/// One step of X's rewind through a summary, and how far before its end X from the end leaves it,
/// in seconds (Curtis, 2026-11-13, 19:36; 10 since 2026-11-14, 15:49, 5 until then).
public let speechStepBackSeconds = 10.0

/// One step of B's skip through a summary, in seconds (Curtis, 2026-11-15; the back step's 10
/// from 2026-11-14, 15:49 until then).
public let speechStepAheadSeconds = 5.0

/// A paused position after X's rewind: one step back, never before the start. A negative one counts
/// from the end (X from the end's, endPaused) and goes a further step back with no floor, since only
/// whoever plays it knows the length: va-speak or the phone starts it no earlier than the start.
public func rewoundPosition(_ position: Double) -> Double {
    position < 0 ? position - speechStepBackSeconds : max(0, position - speechStepBackSeconds)
}

/// Where B's skip plays a summary from: one step ahead of where it was paused.
public func skippedPosition(_ position: Double) -> Double { position + speechStepAheadSeconds }

/// What an X tap does. A release before X's hold counts is a tap; a hold that reaches it is the deny.
public enum XAction: String, Equatable, Sendable {
    case pause, rewind, rewindFromEnd = "rewind from end", nothingToReplay = "nothing to replay", deny
}

/// X released after `held` seconds: pause a summary that is playing (run/playing.json names a live
/// va-speak), move one that is paused (run/paused.json) a step back and keep it paused (Curtis,
/// 2026-11-13, 19:36: X no longer resumes; B does), or with neither, leave the tab in front's last
/// summary paused a step before its end, if it is `saved` where X from the end can be offered
/// (canRewindFromEnd) (Curtis, 2026-11-14: X goes back and never starts playback; B plays it from
/// there). A's kept parts change nothing: X's tap never cancels them (specs/parts-listen-between.md,
/// decision 2, Curtis, 2026-11-19; a single Y tap does). The hold denies.
public func xAction(held: Double, playing: Bool, paused: Bool, saved: Bool) -> XAction {
    if holdCounts(.x, seconds: held) { return .deny }
    if playing { return .pause }
    if paused { return .rewind }
    return saved ? .rewindFromEnd : .nothingToReplay
}

/// X's tap in its run (TapRun), with the double tap beside it (Curtis, 2026-11-13): at the first
/// release a pause or a rewind acts, at once, so neither waits for the window. The single tap, once
/// the window has passed with no second press, rewinds from the end (xAction), unless the first
/// release acted. A double tap sends the recap (quickReply); while paused, its first release has
/// already taken the pause a step back, with a tick. `actedAtFirst`: the run's
/// first release paused or rewound.
public func xTapAction(_ tap: Tap, actedAtFirst: Bool, playing: Bool, paused: Bool, saved: Bool) -> XAction? {
    switch tap {
    case .first: return playing ? .pause : paused ? .rewind : nil
    case .single:
        return actedAtFirst ? nil : xAction(held: 0, playing: playing, paused: paused, saved: saved)
    case .double: return nil
    }
}

/// What a B tap does, once the double tap's window has passed with no second press (Curtis,
/// 2026-11-13, 19:38): skip a summary that is playing a step ahead, resume one that is paused from
/// exactly where it is, or with neither play the tab in front's last summary from its start, if one
/// is `saved` (Curtis, 2026-11-14: B is play; the replay was X's tap until then). With a summary
/// waiting unheard in run/waiting/ (one that got only the waiting tone), it plays that instead, unless
/// the saved one is newer (AO-13, Curtis, 2026-11-17: the unheard one wins).
public enum BTapAction: String, Equatable, Sendable {
    case skip, resume, replay, playWaiting = "play waiting", nothingToReplay = "nothing to replay"
}

/// `saved`: when the tab's last.json was written (its modification time), nil with none; `waiting`:
/// the tab's newest waiting summary's key (waitingKey, when its turn's Stop hook started), nil with
/// none. Epoch seconds. A summary cut off while it played keeps its waiting file, but its last.json
/// was written after its hook started, so B replays its saved audio, as before.
public func bTapAction(playing: Bool, paused: Bool, saved: Double?, waiting: Double? = nil) -> BTapAction {
    if playing { return .skip }
    if paused { return .resume }
    if let waiting, saved.map({ waiting > $0 }) ?? true { return .playWaiting }
    return saved != nil ? .replay : .nothingToReplay
}

public let nothingToReplaySpeech = "Nothing to replay."

/// run/playing.json, written by va-speak while a summary or replay plays: the pid an X tap pauses
/// (with SIGUSR1). Nil when the file isn't va-speak's.
public func playingPid(_ data: Data) -> Int32? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let pid = object["pid"] as? Int, pid > 1 else { return nil }
    return Int32(pid)
}

/// run/paused.json, written by va-speak when an X tap (or B's skip) paused it, or by the listener for
/// an X tap from the end (endPaused): the session, where a resume starts (`position`, which X's
/// rewind moves back; negative after X from the end, that many seconds before the end, which the
/// device that plays it works out from its own audio), the furthest point heard (`heard`, the
/// position when the file has none: va-speak writes none, and the rewind keeps it), its waiting
/// files, and the process whose download a resume follows (nil when there is none).
public struct PausedSpeech: Equatable, Sendable {
    public let session: String
    public let position: Double
    public let heard: Double
    public let waiting: [String]
    public let downloadPid: Int32?
    public init(session: String, position: Double, heard: Double? = nil, waiting: [String] = [], downloadPid: Int32? = nil) {
        self.session = session; self.position = position; self.heard = heard ?? position
        self.waiting = waiting; self.downloadPid = downloadPid
    }

    /// B's skip: the same summary, from a step past where it was paused (skippedPosition).
    public var skipped: PausedSpeech {
        PausedSpeech(session: session, position: skippedPosition(position), heard: heard, waiting: waiting, downloadPid: downloadPid)
    }
}

public func parsePaused(_ data: Data) -> PausedSpeech? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let session = object["session"] as? String, !session.isEmpty,
          let position = object["position"] as? Double else { return nil }
    return PausedSpeech(session: session, position: position,
                        heard: (object["heard"] as? Double).map { max(0, $0) },
                        waiting: object["waiting"] as? [String] ?? [],
                        downloadPid: (object["download_pid"] as? Int).map { Int32($0) })
}

/// run/paused.json once va-speak `pid` has written it (its `pid` field), as B's skip waits for after
/// its SIGUSR1; nil before then, or for another's pause.
public func parsePaused(_ data: Data, pausedBy pid: Int32) -> PausedSpeech? {
    playingPid(data) == pid ? parsePaused(data) : nil
}

/// run/paused.json after an X tap's rewind: its `position` a step back (rewoundPosition) and its
/// `heard` kept as it was, so a summary heard in part still counts as heard (heardWaiting). Its
/// other fields are kept. Nil when the file isn't a pause (parsePaused).
public func rewindPaused(_ data: Data) -> Data? {
    guard let paused = parsePaused(data),
          var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    object["position"] = rewoundPosition(paused.position)
    object["heard"] = paused.heard
    return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

/// run/tmp/<session>/last.json, the session's last saved summary (va-speak's `finish`): its text, and
/// its format, `pcm` or `aiff` for audio saved here, `phone` for one that played on the phone in Mac
/// mode (its text only), empty when the file has none. Nil when the file isn't a JSON object.
public struct SavedSummary: Equatable, Sendable {
    public let text: String
    public let format: String
    public init(text: String, format: String) { self.text = text; self.format = format }
}

public func parseSavedSummary(_ data: Data) -> SavedSummary? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    return SavedSummary(text: object["text"] as? String ?? "", format: object["format"] as? String ?? "")
}

/// Whether an X tap from the end is offered for the saved summary (Decision 10 of
/// specs/archive/play-rewind-buttons.md, Curtis, 2026-11-14): at the desk only for one whose audio is here
/// (format `pcm` or `aiff`), since va-speak can speak a `phone` one only from its start; in Mac mode
/// for any, since the Mac can't know whether the phone still has its audio (when it doesn't, B plays
/// it from its start). Otherwise X says "Nothing to replay.".
public func canRewindFromEnd(_ saved: SavedSummary, macMode: Bool) -> Bool {
    macMode || ["pcm", "aiff"].contains(saved.format)
}

/// run/paused.json for an X tap from the end (Curtis, 2026-11-14): the tab's last summary paused a
/// step before its end, as the position -speechStepBackSeconds (Decision 10: counted from the end, so the
/// device that plays it works it out from its own audio, va-speak here and the phone in Mac mode),
/// which a B tap plays from there as a resume and further X taps take back (rewoundPosition).
/// `waiting` holds the tab's run/waiting/ files with their texts. They go in only when they are the
/// saved summary (their texts, joined as a landing joins them, are its text), so that playing it to
/// the end deletes them, as a resume does; a newer summary that waited in the background while an
/// older one is saved is never deleted unheard. `heard` is 0, since the tap played none of it
/// (heardWaiting), and there is no `pid`, since no va-speak paused it.
public func endPaused(session: String, saved: SavedSummary, waiting: [(file: String, text: String)]) -> Data? {
    let object: [String: Any] = ["session": session, "position": -speechStepBackSeconds, "heard": 0,
                                 "waiting": savedWaiting(saved, waiting: waiting), "download_pid": NSNull()]
    return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

/// The tab's run/waiting/ files that are its saved summary (their texts, joined as a landing joins
/// them, are last.json's text), for a replay or a pause from the end to delete once played to the end;
/// none when they hold a different, newer summary, which must never go unheard. B's replay passes
/// them, so a summary cut off after its download and then heard in full by B doesn't play again on
/// the next visit (AO-13).
public func savedWaiting(_ saved: SavedSummary, waiting: [(file: String, text: String)]) -> [String] {
    let own = !waiting.isEmpty && arrivalSummaries(waiting.map(\.text)).joined(separator: " ")
        == saved.text.trimmingCharacters(in: .whitespacesAndNewlines)
    return own ? waiting.map(\.file) : []
}

/// run/playing.json's summary: its session, the waiting files it plays, and what its position is
/// worked out from, as va-speak's pause does: where it began (`startS`), when audio first reached the
/// player (`started`, epoch seconds; nil before that) and the lead of silence before the words.
public struct PlayingSpeech: Equatable, Sendable {
    public let session: String
    public let waiting: [String]
    public let startS: Double
    public let started: Double?
    public let leadMS: Double
    public init(session: String, waiting: [String] = [], startS: Double = 0, started: Double? = nil, leadMS: Double = 0) {
        self.session = session; self.waiting = waiting; self.startS = startS; self.started = started; self.leadMS = leadMS
    }

    /// How far into the summary it is at `now` (epoch seconds): `startS` plus the time since
    /// `started`, less the lead, never before `startS`.
    public func position(now: Double) -> Double {
        guard let started else { return startS }
        return startS + max(0, now - started - leadMS / 1000)
    }
}

public func parsePlaying(_ data: Data) -> PlayingSpeech? {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let session = object["session"] as? String, !session.isEmpty else { return nil }
    return PlayingSpeech(session: session, waiting: object["waiting"] as? [String] ?? [],
                         startS: (object["start_s"] as? NSNumber)?.doubleValue ?? 0,
                         started: (object["started"] as? NSNumber)?.doubleValue,
                         leadMS: (object["lead_ms"] as? NSNumber)?.doubleValue ?? 0)
}

/// A summary counts as heard once this much of it has played. Under it, a press that cut it off
/// (an A hold begun just as it started) leaves it unheard, so a prompt keeps it.
public let heardSeconds = 3.0

/// The waiting summaries heard in part when a press stops speech at `now`: the files of the summary
/// that is playing, or of the one that is paused (by its `heard`, which X's rewind leaves), if
/// `heardSeconds` of it has played. A prompt then sent to their tab drops them (Curtis, 2026-11-13:
/// acted on, they shouldn't replay on the next visit); one that never started stays, to be heard.
public func heardWaiting(playing: PlayingSpeech?, paused: PausedSpeech?, now: Double) -> [String] {
    var files: [String] = []
    if let playing, playing.position(now: now) >= heardSeconds { files += playing.waiting }
    if let paused, paused.heard >= heardSeconds { files += paused.waiting }
    return files
}

/// Of the heard waiting files, the ones of this session: run/waiting/<session>/<file>.
public func heardFiles(_ heard: Set<String>, session: String) -> [String] {
    heard.filter { URL(fileURLWithPath: $0).deletingLastPathComponent().lastPathComponent == session }.sorted()
}

/// Resumes a paused summary (B's tap, or its skip from `skipped`): a replay from exactly its
/// position (a negative one counted from the end, which va-speak or, in Mac mode, the phone works
/// out) that follows its download if that is still running, and deletes its waiting files once it
/// reaches the end (va-speak counts a start at or past the end as reaching it).
public func resumeArguments(mac: String, paused: PausedSpeech) -> [String] {
    var arguments = replayArguments(mac: mac, session: paused.session) + [String(format: "%.3f", paused.position)]
    if let pid = paused.downloadPid { arguments += ["--download-pid", String(pid)] }
    if !paused.waiting.isEmpty { arguments += ["--waiting"] + paused.waiting }
    return arguments
}

/// For `pkill -f`: va-speak itself (run by zsh from its shebang) and the curl and ffplay it starts,
/// which carry the marker "va-speak" as an argument. Anchored, so an editor or a shell that only
/// names the script isn't matched. `say` is stopped by name.
public let speechProcessPattern = "^/bin/zsh [^ ]*bin/va-speak |^curl .*-A va-speak |ffplay .*-window_title va-speak "

public let noSessionSpeech = "No session. Hold Y to start one."
public let emptySpeech = "Didn't catch that."
/// A silent take skips Whisper, so its "Didn't catch that." would start the moment the take ends,
/// while the Shokz are still leaving their call link, and its start was cut off (2026-11-12). Every
/// other reply comes after Whisper, about 1.1 s later, and is heard whole; this one waits as long.
public let silentTakeExtraLeadMS = 1100
public let answerRequestFirstSpeech = "Answer the request first."

/// What to say when va-send refuses (its exit code), or nil when it sent the text.
public func refusalSpeech(sendExit: Int32) -> String? {
    switch sendExit {
    case 0: return nil
    case 2: return noSessionSpeech
    case 3: return answerRequestFirstSpeech
    case 4: return "That session isn't waiting for voice. Hold Y to start one."
    default: return "Couldn't send that."
    }
}

/// What to do with Y's new tab once the take is over. The tab opens at the tick, so the coordinator
/// starts while you speak; the take's words are its name (newTabRename). A take with no words (too
/// short, silent, or an empty transcript) or no name closes it.
public enum NewTabStep: Equatable, Sendable {
    /// Nothing was opened and there is nothing to send.
    case none
    /// Words, but no tab yet (`--once`, or a hold released before the tick): open one, then send.
    case open
    /// Words, and the tab is open: send its rename once its session is up.
    case send
    /// No words: close the tab opened at the tick.
    case close
}

public func newTabStep(hasWords: Bool, opened: Bool) -> NewTabStep {
    switch (hasWords, opened) {
    case (true, true): return .send
    case (true, false): return .open
    case (false, true): return .close
    case (false, false): return .none
    }
}

/// va-new's output, "<worktree id> <tab id>", or nil when it isn't two fields.
public func parseNewTab(_ output: String) -> (worktree: String, tab: String)? {
    let fields = output.split(whereSeparator: \.isWhitespace).map(String.init)
    guard fields.count == 2 else { return nil }
    return (fields[0], fields[1])
}

/// The reply typed into the tab in front as its next prompt: B or X held with no permission request
/// waiting, or R, B, X or Y double tapped (`double`). Each button has a theme (Curtis, 2026-11-13): R
/// is recommendations (its hold's "Go with your recommendation." is recommendationReply in
/// Suggestion.swift), B approvals and what comes next, X explaining and what was done (X held asks
/// for the last reply again in more detail since 2026-11-16, "Pause for now." until then: Curtis
/// rarely sends a bare no, and often needs a fuller explanation), and Y's double tap asks whether
/// the tab can be closed (doneQuestion). Once sent, its own short line is said, with no tick
/// (sentPromptSpeech).
public func quickReply(_ button: Button, double: Bool = false) -> String? {
    switch (button, double) {
    case (.b, false): return "Yes, proceed."
    case (.x, false): return explainAgainReply
    case (.r, true): return "What is your recommendation?"
    case (.b, true): return "What's open and what's the next step?"
    case (.x, true): return "In two sentences, recap what you've recently completed."
    case (.y, true): return doneQuestion
    default: return nil
    }
}

/// X held with no permission request waiting (Curtis, 2026-11-16, queue item VA-77).
public let explainAgainReply = "I didn't follow your last reply. Explain it again in more detail, in plain words."

/// Y double tapped (Curtis, 2026-11-13, 12:38 and 12:42): asks the tab in front whether its work is
/// done and the tab can be closed. Nothing closes it: that stays L's hold and Start's "close tab".
public let doneQuestion = "Is the work in this tab complete, and can it be closed?"
/// Its line from Claude's side (sentPromptSpeeches), Curtis's wording (2026-11-15; "Checking to see
/// if we're done here." from 2026-11-13, 12:42).
public let doneQuestionSpeech = "I'll check if we're done here."

/// What the listener says once a button has sent a prompt (R, B or X, held or double tapped, and Y
/// double tapped): not the prompt, which is Curtis's side, but a short line from Claude's side, each
/// its own so the line says which button counted, in the voice the rest of the speech uses (Curtis,
/// 2026-11-13, 12:17; until then the prompt itself, in another ElevenLabs voice). The prompts typed
/// are unchanged. The lines are Curtis's (2026-11-14 and 2026-11-15). Only B double tapped's and
/// acceptedSuggestionSpeech end with "!"; the others end with a full stop, fine as a flat phrase,
/// and B held's "Great" is upbeat enough without one (Curtis, 2026-11-15, after hearing them).
/// R's accepted suggestion, the only prompt a button sends that isn't fixed, says
/// acceptedSuggestionSpeech: its words were said after the summary ("I suggest: …").
public let sentPromptSpeeches: [String: String] = [
    recommendationReply: "Great, I'll go with my recommendation.",
    "What is your recommendation?": "I'll put together a recommendation.",
    "Yes, proceed.": "Great, I'll proceed.",
    "What's open and what's the next step?": "I'll check next steps!",
    explainAgainReply: "Okay, I'll explain further.",
    "In two sentences, recap what you've recently completed.": "I'll put together a recap.",
    doneQuestion: doneQuestionSpeech,
]
public let acceptedSuggestionSpeech = "Suggestion taken!"
public func sentPromptSpeech(_ prompt: String) -> String { sentPromptSpeeches[prompt] ?? acceptedSuggestionSpeech }

/// A double tapped (Curtis, 2026-11-13; Y's double tap until 12:38): the state of the session in the
/// tab in front, as one plain line from its session file (ClaudeSession's `status` and `activeAt`):
/// "busy" working, "idle" idle, "waiting" a dialog open in the terminal, "shell" a shell command
/// running, with how long in whole minutes when it has a time ("Working, for 4 minutes.").
/// bin/va-status opens its sentence with it, and it is said alone when that call gives none. Copilot's
/// time is its hooks' status file's `statusUpdatedAt` (specs/archive/copilot-voice-parity.md, step 2), absent
/// in a file from before 2026-11-16. `background`, the tab's background tasks (Activity.swift),
/// ends it when not zero ("Working, for 4 minutes, 2 in background.", "Idle, 3 in background."); the
/// listener passes va-status the line without it, and says the count after its sentence (statusSpeech).
public func stateLine(status: String?, activeAt: Double?, now: Double, background: Int = 0) -> String {
    let state: String
    switch status {
    case "busy": state = "Working"
    case "idle": state = "Idle"
    case "waiting": state = "Waiting on a dialog in the terminal"
    case "shell": state = "Running a shell command"
    case let other?: state = "Status \(other)"
    case nil: return "No status."
    }
    var parts = [state]
    if let activeAt {
        let minutes = Int(max(0, now - activeAt) / 60)
        parts.append("for " + (minutes == 0 ? "under a minute" : minutes == 1 ? "1 minute" : "\(minutes) minutes"))
    }
    if background > 0 { parts.append("\(background) in background") }
    return parts.joined(separator: ", ") + "."
}

/// bin/va-status: the sentence for A's double tap, from the session's transcript and its state line.
/// It prints the sentence, or exits non-zero with none (1 no turn in the transcript, 2 the call
/// failed, 3 it took over 15 s, 4 it said nothing).
public func statusArguments(mac: String, transcript: String, state: String) -> [String] {
    ["\(mac)/bin/va-status", transcript, state]
}

/// What A's double tap says: va-status's sentence on one line, without backticks (`say`, the last
/// fallback, reads them aloud), then "N in background." when `background` isn't zero (Curtis,
/// 2026-11-14: the model never sees the count, so it is never dropped or reworded); or the state line
/// alone when there is none, which then carries the count itself (stateLine's `background`).
public func statusSpeech(_ sentence: String?, state: String, background: Int = 0) -> String {
    let text = (sentence ?? "").split(whereSeparator: \.isNewline).joined(separator: " ")
        .replacingOccurrences(of: "`", with: "").trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty else { return state }
    return background > 0 ? "\(text) \(backgroundSpeech(background))" : text
}

/// What A's double tap says at once, from Claude's side and in the voice the rest of the speech uses,
/// as R, B and X say a line for the prompt they sent (sentPromptSpeech; Curtis, 2026-11-13, 09:49:
/// "for consistency", and 12:17; until then "What's the status?" in another ElevenLabs voice). Nothing is sent.
/// Like a silent take's reply, it starts the moment a take ends, while the Shokz are leaving their
/// call link, so it has silentTakeExtraLeadMS more lead. The sentence waits for it to end and has the
/// same extra lead: with the normal one alone, its start was cut off after a double tap (Curtis,
/// 2026-11-13, 09:49; speak.log had route bluetooth, lead 500 ms).
public let statusPrompt = "Checking status."
public func statusPromptArguments(mac: String) -> [String] {
    speakArguments(mac: mac, text: statusPrompt, extraLeadMS: silentTakeExtraLeadMS)
}
public func statusSentenceArguments(mac: String, text: String) -> [String] {
    speakArguments(mac: mac, text: text, kind: "summary", extraLeadMS: silentTakeExtraLeadMS)
}

/// How long A's double tap holds the speech queue (run/hold) from the tap, so no summary starts while
/// va-status writes the sentence: its call is killed after 15 s, and the lookups and the transcript
/// take well under the 5 s more. Once the sentence (or a refusal) is launched, the hold drops to
/// queueHoldSeconds, and va-speak itself holds the queue while it plays.
public let statusHoldSeconds = 20.0

/// What a refusal during a turn says, naming the agent.
public func agentWorkingSpeech(_ agent: Agent) -> String { "\(agent.spokenName) is still working." }
public let stillWorkingSpeech = agentWorkingSpeech(.claude)

/// Start held: the exact agent command a take names, or nil when it names none. Takes the
/// cleaned transcript. Case and punctuation are ignored, and a leading "slash" (Whisper writes
/// "/clear" or "slash clear") is dropped. /rename keeps the rest of the take as Whisper wrote it,
/// without a trailing full stop; "rename" with no name gives nil.
public func slashCommand(_ transcript: String, agent: Agent = .claude) -> String? {
    let phrase = commandPhrase(transcript)
    if let plain = plainCommands(agent).first(where: { $0.phrases.contains(phrase) }) { return plain.command }
    guard let match = renamePattern.firstMatch(in: transcript, range: NSRange(transcript.startIndex..., in: transcript)),
          let range = Range(match.range(at: 1), in: transcript)
    else { return nil }
    return renameCommand(name: String(transcript[range]))
}

/// "/rename <name>" for a name as Whisper wrote it, without the whitespace around it, a trailing
/// full stop, or quotes Whisper put around the whole name; nil when it has no letter or number.
/// Start's rename (slashCommand) and Y's take (newTabRename) both clean the name this way.
func renameCommand(name raw: String) -> String? {
    var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    while name.last == "." || name.last?.isWhitespace == true { name.removeLast() }
    // Quotes Whisper put around the whole name are not part of it: "Voice work". or "Voice work."
    if let first = name.first, let last = name.last, name.count > 1,
       "\"“'‘".contains(first), "\"”'’".contains(last) {
        name = String(name.dropFirst().dropLast())
        while name.last == "." || name.last?.isWhitespace == true { name.removeLast() }
    }
    guard name.contains(where: { $0.isLetter || $0.isNumber }) else { return nil }
    return "/rename \(name)"
}

/// Y held: the take names the new tab (Curtis, 2026-11-14, 19:47 and 19:50: "after pressing and
/// holding Y, I simply state the name of the tab. It performs the rename, and then the subsequent
/// press and hold of A actually begins my first prompt."). The whole take is the name, cleaned as
/// Start's rename cleans it; typed as "/rename <name>" once the tab's session is up, the same command
/// in Claude Code and Copilot CLI. Nil when the take has no name: the tab closes, as for no words.
public func newTabRename(_ take: String) -> String? { renameCommand(name: take) }

/// What the listener says once Y's rename is typed: a /rename starts no turn, so no Stop hook speaks.
public func newTabNamedSpeech(_ command: String) -> String {
    let name = command.dropFirst("/rename ".count)
    return "Named \(name)" + (name.last.map { "!?".contains($0) } == true ? "" : ".")
}

/// Why A or Start won't type into a session with this status (the session file's), or nil when it
/// will. A typed session's dialog has no pending request, so va-send doesn't refuse it, and on a
/// dialog ("waiting") the Return would answer it (checked 2026-11-11). Every other status takes
/// the text: during a turn ("busy") Claude Code queues it. "shell" is not refused: it is also the
/// status of an idle session with a background shell still running (seen 2026-11-11).
public func typingRefusal(status: String?) -> String? {
    status == "waiting" ? answerRequestFirstSpeech : nil
}

/// The commands Start types that take no argument: the phrases that name each one (the whole take,
/// lowercased, punctuation read as spaces, a leading "slash" dropped) and what the listener says
/// once it is typed, for each agent. To add one, add a line here and a test. /rename, which takes a
/// name, is below. Copilot CLI has the same /clear, /copy, /restart and /rename, its own /model
/// lines, and no /effort command (spec mac-copilot-cli, step 10).
func plainCommands(_ agent: Agent) -> [(command: String, phrases: Set<String>, speech: String)] {
    switch agent {
    case .claude: return claudeCommands
    case .copilot: return copilotCommands
    }
}
let claudeCommands = sessionCommands(.claude) + modelCommands + effortCommands
let copilotCommands = sessionCommands(.copilot) + copilotModelCommands

/// /clear, /copy and /restart, which both agents have; "restart <agent>" names the agent.
func sessionCommands(_ agent: Agent) -> [(command: String, phrases: Set<String>, speech: String)] {
    [("/clear", ["clear", "clear the session", "reset"], "Cleared"),
     ("/copy", ["copy", "copy that", "copy the last response"], "Copied"),
     ("/restart", ["restart", "restart \(agent.spokenName.lowercased())", "restart the session"], "Restarting")]
}

/// "/model <alias>": an alias with no version is the latest model of that family (claude --help,
/// 2.1.322), so the table needn't change when a new version ships.
let modelCommands = [("sonnet", "Sonnet"), ("opus", "Opus"), ("fable", "Fable")].map { alias, name in
    (command: "/model \(alias)", phrases: modelPhrases(alias), speech: "Model: \(name)")
}

/// "/model <id>" for Copilot CLI, whose /model takes a model ID and sets it for the session
/// (`/model [--session|…] [MODEL|auto TIER]`, the CLI command reference, 1.0.112). The two models
/// a Copilot plan may offer: Terra, the summary model, and Sol, the coordinator's (spec mac-copilot-cli,
/// decisions 7 and 15). The IDs carry a version, so a new one means a new line here.
let copilotModelCommands = [("terra", "gpt-6.1-terra", "Terra"), ("sol", "gpt-6.1-sol", "Sol")].map { word, id, name in
    (command: "/model \(id)", phrases: modelPhrases(word), speech: "Model: \(name)")
}

/// The takes that name a model: the word alone or after "model", "use", "switch to" and the rest.
func modelPhrases(_ word: String) -> Set<String> {
    [word, "model \(word)", "switch to \(word)", "use \(word)", "set model to \(word)",
     "set the model to \(word)", "switch model to \(word)", "change model to \(word)"]
}

/// "/effort <level>", Claude Code's names for its reasoning levels: low, medium, high, xhigh, max
/// (claude --help and the model-config docs, 2.1.322). Each needs "effort" or "reasoning" in the
/// take, so a bare "high" isn't a command. "Ultra" is not a level (/effort ultracode is a separate mode).
let effortCommands = [("low", ["low"], "low"), ("medium", ["medium"], "medium"), ("high", ["high"], "high"),
                      ("xhigh", ["extra high", "x high", "xhigh"], "extra high"),
                      ("max", ["max", "maximum"], "max")].map { level, spoken, name in
    (command: "/effort \(level)",
     phrases: Set(spoken.flatMap { word in
         ["effort \(word)", "\(word) effort", "set effort to \(word)", "set the effort to \(word)",
          "effort level \(word)", "reasoning \(word)", "\(word) reasoning"]
     }),
     speech: "Effort: \(name)")
}
/// "rename <name>", "rename to <name>", "rename this session [to] <name>", "call this session <name>",
/// after an optional "slash". The phrase's words are separated by spaces or punctuation; the name
/// only by spaces, a comma or a colon, so it keeps its own leading punctuation ("#42", "to-do").
/// Group 1 is the name.
let renamePattern = try! NSRegularExpression(
    pattern: #"^[\s\p{P}]*(?:slash[\s\p{P}]+)?(?:rename(?:[\s\p{P}]+this[\s\p{P}]+session)?(?:[\s\p{P}]+to)?|call[\s\p{P}]+this[\s\p{P}]+session)(?:[\s,:]+(.*?))?[\s.]*$"#,
    options: [.caseInsensitive])

/// What the listener says once va-send has typed a command: these start no turn, so no Stop hook speaks.
public func slashCommandSpeech(_ command: String, agent: Agent = .claude) -> String {
    plainCommands(agent).first(where: { $0.command == command })?.speech
        ?? "Renamed to \(command.dropFirst("/rename ".count))"
}

/// What the listener says when a Start take names no command.
public func notACommandSpeech(_ text: String) -> String { "Not a command: \(text)" }

/// A take as the phrase tables list it: lowercased, punctuation read as spaces, a leading "slash" dropped.
func commandPhrase(_ transcript: String) -> String {
    let letters: [Character] = transcript.lowercased().replacingOccurrences(of: "/", with: " slash ")
        .map { $0.isLetter || $0.isNumber ? $0 : " " }
    var words = String(letters).split(separator: " ").map(String.init)
    if words.first == "slash" { words.removeFirst() }
    return words.joined(separator: " ")
}

/// Start held, saying "paste": the clipboard's text goes to the tab in front as its next prompt.
/// Claude Code has no command for it, so va-send types it as a terminal paste. Checked before
/// slashCommand; no phrase is in both.
public func isPasteCommand(_ transcript: String) -> Bool { pastePhrases.contains(commandPhrase(transcript)) }
let pastePhrases: Set<String> = ["paste", "paste that", "paste it", "paste the clipboard", "paste clipboard"]

public let pasteSpeech = "Pasted"
public let emptyClipboardSpeech = "The clipboard is empty."

/// The prompt a paste sends: the clipboard's text with Windows line ends made plain and the
/// bracketed-paste markers taken out (one inside the text would end the paste early and type the
/// rest as keys, Return and all), trimmed. Nil when nothing is left.
public func clipboardPrompt(_ clipboard: String?) -> String? {
    guard var text = clipboard else { return nil }
    text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    for marker in ["\u{1B}[200~", "\u{1B}[201~"] { text = text.replacingOccurrences(of: marker, with: "") }
    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return text.isEmpty ? nil : text
}

/// Start held, saying "close tab": the tab in front is closed in Supacode, which ends its Claude
/// session. Claude Code's /exit would leave the tab open on a shell, so the listener closes the tab
/// itself. A phrase must name the tab or session: a bare "close" is too easy to say by accident.
/// Whisper often writes "closed" for "close", so each phrase also counts with "closed".
/// Checked before slashCommand; no phrase is in both.
public func isCloseTabCommand(_ transcript: String) -> Bool { closeTabPhrases.contains(commandPhrase(transcript)) }
let closeTabPhrases: Set<String> = Set(["close", "closed"].flatMap { verb in
    ["tab", "this tab", "the tab", "session", "this session", "the session"].map { "\(verb) \($0)" }
})

/// Why Start won't close a tab whose Claude session has this status, or nil when it will. Closing
/// during a turn would throw the turn away, and on a dialog the request is still waiting. A tab with
/// no Claude session (nil) closes.
public func closeTabRefusal(status: String?, agent: Agent = .claude) -> String? {
    switch status {
    case "busy": return agentWorkingSpeech(agent)
    case "waiting": return answerRequestFirstSpeech
    default: return nil
    }
}

/// What the listener says once the tab is closed: the name of the tab now in front, or "Closed." with
/// none to name.
public func closedTabSpeech(next: String?) -> String {
    guard let next, !next.isEmpty else { return "Closed." }
    return next   // no "Closed." first: the tab changing says it (Curtis, 2026-11-13)
}

/// How long an L hold's close waits before it speaks, so its tick is heard first: the tick's lead
/// (`toneLeadMS`, the silence before the tone) less the time since the tick started. va-speak's own
/// lead then puts about half a second between the tick and the name (Curtis, 2026-11-13: under
/// "Closed." and the name, the tick wasn't heard).
public func closeSpeechDelay(tickLeadMS: Int, sinceTick: Double) -> Double {
    max(0, Double(tickLeadMS) / 1000 - sinceTick)
}
public let closeFailedSpeech = "Couldn't close the tab."

/// Start held, saying "voice on" or "voice off": the voice switch, flipped with bin/va-voice. On, every
/// Supacode tab is a voice tab, typed or spoken; off removes the switch and every voice mark. It needs
/// no tab in front. True for on, false for off, nil when the take is neither. Checked before
/// slashCommand; no phrase is in another table.
public func voiceSwitch(_ transcript: String) -> Bool? {
    let phrase = commandPhrase(transcript)
    if voiceOnPhrases.contains(phrase) { return true }
    if voiceOffPhrases.contains(phrase) { return false }
    return nil
}

/// The phrases, with what Whisper makes of them ("Voice-on.", "Voices on.", "Voice of."), alone or
/// followed by "everywhere", "for every tab" and the like.
let voiceOnPhrases = voiceSwitchPhrases(["voice on", "voices on", "voice one", "voiceon", "turn voice on",
                                         "turn on voice", "turn the voice on", "turn on the voice",
                                         "voice mode on", "turn voice mode on", "turn on voice mode"])
let voiceOffPhrases = voiceSwitchPhrases(["voice off", "voices off", "voice of", "voiceoff", "turn voice off",
                                          "turn off voice", "turn the voice off", "turn off the voice",
                                          "voice mode off", "turn voice mode off", "turn off voice mode",
                                          "all voice off"])
func voiceSwitchPhrases(_ cores: [String]) -> Set<String> {
    let endings = ["", " everywhere", " for every tab", " for all tabs", " in every tab", " in all tabs", " for all"]
    return Set(cores.flatMap { core in endings.map { core + $0 } })
}

public func voiceSwitchArguments(mac: String, on: Bool) -> [String] { ["\(mac)/bin/va-voice", on ? "on" : "off"] }
public func voiceSwitchSpeech(on: Bool) -> String { on ? "Voice on for every tab." : "Voice off." }
public let voiceSwitchFailedSpeech = "Couldn't switch voice."

/// Start held, saying "open chat": a new tab in front, in the worktree Y's tab would open in, running
/// the Mac chat (bin/va-chat, specs/archive/mac-chat.md) by `va-new --chat`. Checked before
/// openRepoName, so "open chat" never opens a repo named like "chat" ("go to chat" still does). Like
/// "open <repo>" it types into no tab, so it needs no tab in front and acts with a request waiting.
public func isOpenChatCommand(_ transcript: String) -> Bool { openChatPhrases.contains(commandPhrase(transcript)) }
let openChatPhrases: Set<String> = [
    "open chat", "open a chat", "open the chat", "open new chat", "open a new chat", "open mac chat",
    "openchat",   // Whisper joins the words, as for "open <repo>"
    "start chat", "start a chat", "start new chat", "start a new chat", "start mac chat",
    "new chat", "a new chat", "new mac chat",
]
public func openChatArguments(mac: String) -> [String] { ["\(mac)/bin/va-new", "--chat"] }
public let chatOpenedSpeech = "Chat opened."
public let openChatFailedSpeech = "Couldn't open a chat."

/// Start held, saying "open a new talk tab": a new tab in front, in the worktree Y's tab would open
/// in, running the talk launcher (`talk`, a talk tab with no context, specs/talk-mode.md, decision 1)
/// by `va-new --talk`. Checked beside "open chat", before openRepoName, so it never opens a repo
/// named like "talk tab". Like "open chat" it types into no tab.
public func isOpenTalkCommand(_ transcript: String) -> Bool { openTalkPhrases.contains(commandPhrase(transcript)) }
let openTalkPhrases: Set<String> = [
    "open a new talk tab", "open new talk tab", "open a talk tab", "open talk tab", "open the talk tab",
    "open talk mode", "open a talk", "open a new talk",
    "opentalk tab",   // Whisper joins the words, as for "open <repo>"
    "start a new talk tab", "start a talk tab", "start talk tab", "start new talk tab", "start talk mode",
    "start a talk", "start a new talk",
    "new talk tab", "a new talk tab", "talk tab", "talk mode",
]
public func openTalkArguments(mac: String) -> [String] { ["\(mac)/bin/va-new", "--talk"] }
public let talkOpenedSpeech = "Talk tab opened."
public let openTalkFailedSpeech = "Couldn't open a talk tab."
/// `va-new --talk`'s exit when no launcher of ours is set up (no Copilot talk alias, or no
/// ~/.claude/bin/talk): it opened no tab (Curtis, 2026-11-18, 11:51; specs/talk-mode.md, decision 10).
public let talkNotSetUpExit: Int32 = 3
public let talkNotSetUpSpeech = "Talk isn't set up."
/// What Start's "open a new talk tab" says for `va-new --talk`'s exit status.
public func openTalkSpeech(status: Int32) -> String {
    switch status {
    case 0: return talkOpenedSpeech
    case talkNotSetUpExit: return talkNotSetUpSpeech
    default: return openTalkFailedSpeech
    }
}

/// Start held, saying "open <repo>" or "go to <repo>": the repo part of the take as a match key
/// (`repoKey`), or nil when the take is no open phrase. The phrase is read on the key itself, so
/// Whisper's joined forms count too ("OpenGarden App." gives "gardenapp"). "Open." alone gives "",
/// which matches no repo. No other Start phrase starts with "open" or "go to" but "open chat"
/// (`isOpenChatCommand`, checked first); "switch to" is the model phrase only (spec mac-open-repo,
/// decision 1). Checked before slashCommand.
public func openRepoName(_ transcript: String) -> String? {
    let key = repoKey(transcript)
    for verb in ["open", "goto"] where key.hasPrefix(verb) { return String(key.dropFirst(verb.count)) }
    return nil
}

/// A name as `matchRepo` compares it: lowercased, letters and digits only ("Arch-Install." is "archinstall").
func repoKey(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

/// What a spoken repo name matches among the repos' main worktrees (Supacode's IDs).
public enum RepoMatch: Equatable { case match(String), tie, miss }

/// How close a name must be to a repo's folder to open it, and how far ahead of the next repo:
/// similarity is 1 minus the edit distance over the longer key's length. A first setting, from the
/// forms in VoiceCoreTests (2026-11-15): the farthest
/// made-up form that should match, "ark and stall" for arch install, is 0.64; "life files" is as close
/// to life ops as to dotfiles (0.56), a tie. Revised when a miss shows up in use.
let repoMatchThreshold = 0.5, repoTieMargin = 0.1

/// The repo a spoken name (`openRepoName`'s key) means: the closest by folder name, when it is close
/// enough (`repoMatchThreshold`) and clearly closer than the next (`repoTieMargin`); else a tie or a miss.
public func matchRepo(_ name: String, worktrees: [String]) -> RepoMatch {
    let scored = worktrees.map { (id: $0, score: repoSimilarity(name, repoKey(worktreeFolder($0)))) }
        .sorted { $0.score > $1.score }
    guard let best = scored.first, !name.isEmpty, best.score >= repoMatchThreshold else { return .miss }
    if scored.count > 1, best.score - scored[1].score < repoTieMargin { return .tie }
    return .match(best.id)
}

/// 1 minus the edit distance (Levenshtein) over the longer key's length: 1 is the same, 0 nothing alike.
func repoSimilarity(_ a: String, _ b: String) -> Double {
    let a = Array(a), b = Array(b)
    guard max(a.count, b.count) > 0 else { return 1 }
    var row = Array(0...b.count)   // row[j]: the distance from a's first i characters to b's first j
    for (i, x) in a.enumerated() {
        var diagonal = row[0]
        row[0] = i + 1
        for (j, y) in b.enumerated() {
            let above = row[j + 1]
            row[j + 1] = min(above + 1, row[j] + 1, diagonal + (x == y ? 0 : 1))
            diagonal = above
        }
    }
    return 1 - Double(row[b.count]) / Double(max(a.count, b.count))
}

/// The repos' main worktrees, one per repo, in Supacode's order; and parsing its output, one ID a line.
public let repoListArguments = ["supacode", "worktree", "list", "--status", "main"]
public func parseWorktreeList(_ output: String) -> [String] {
    output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// Brings a repo's main worktree to the front, so Y's next tab opens there (va-new reads the focused
/// worktree). Checked by hand on 2026-11-15 (spec step 1): it works on a repo with no tab open, and
/// Supacode then opens a shell tab there by itself.
public func openRepoArguments(_ worktree: String) -> [String] { ["supacode", "worktree", "focus", "--worktree", worktree] }

public func openedRepoSpeech(_ worktree: String) -> String { "Opened \(spokenFolder(worktree))." }
public func openRepoFailedSpeech(_ worktree: String) -> String { "Couldn't open \(spokenFolder(worktree))." }
/// A tie or a miss: the repos it knows, by their spoken names, in Supacode's order.
public func knownReposSpeech(_ worktrees: [String]) -> String {
    "I know \(worktrees.map(spokenFolder).joined(separator: ", "))."
}
public let reposUnreadableSpeech = "Couldn't read the repos."

/// Whisper's hint names at the desk: vocabulary.txt's, then each repo's spoken name not already among
/// them (case ignored). Only Whisper's prompt gets the repo names, not the casing fix, so a prompt
/// that says "AI ops" or "Voice Actions" keeps its own casing.
public func hintNames(vocabulary: [String], worktrees: [String]) -> [String] {
    var seen = Set(vocabulary.map { $0.lowercased() })
    return vocabulary + worktrees.map(spokenFolder).filter { seen.insert($0.lowercased()).inserted }
}
