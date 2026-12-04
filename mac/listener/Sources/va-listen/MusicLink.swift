import Foundation
import VoiceCore

/// After each take, how long a Bluetooth headset takes to go back from its call link to its music
/// link: reads the default output's route (Tones.swift's currentOutputRoute) every
/// musicBackPollInterval from va-record's exit, and logs one "output after take" line
/// (VoiceCore's musicBackStep and musicBackFields). One watch at a time: a new take ends the last.
final class MusicLinkWatch: @unchecked Sendable {
    /// One watch; `cutAt` is set when a new take ends it.
    private final class Watch { var cutAt: Date? }
    private let lock = NSLock()
    private var active: Watch?

    /// Starts watching after `button`'s take, whose va-record exited at `exitedAt` (now, if the
    /// listener didn't see it exit). Off the main thread; logs when the watch ends.
    func watch(after button: Button, exitedAt: Date?) {
        let exited = exitedAt ?? Date()
        let watch = Watch()
        lock.withLock {
            if let old = active, old.cutAt == nil { old.cutAt = Date() }
            active = watch
        }
        Thread.detachNewThread { [self] in
            func elapsed(_ at: Date = Date()) -> Int { max(0, Int((at.timeIntervalSince(exited) * 1000).rounded())) }
            let atEnd = currentOutputRoute()
            var route = atEnd
            var outcome = musicBackStep(routeAtEnd: atEnd, route: route, elapsedMS: elapsed())
            while outcome == nil {
                Thread.sleep(forTimeInterval: musicBackPollInterval)
                if let cut = lock.withLock({ watch.cutAt }) {
                    outcome = .cutShort(afterMS: elapsed(cut), still: route)
                    break
                }
                route = currentOutputRoute()
                outcome = musicBackStep(routeAtEnd: atEnd, route: route, elapsedMS: elapsed())
            }
            lock.withLock { if active === watch { active = nil } }
            var entry = musicBackFields(routeAtEnd: atEnd, outcome!)
            entry["button"] = button.rawValue
            log(entry)
        }
    }

    /// A new take is starting: end the watch running now, if there is one, as cut short.
    func cutShort() {
        lock.withLock {
            if let watch = active, watch.cutAt == nil { watch.cutAt = Date() }
            active = nil
        }
    }
}
