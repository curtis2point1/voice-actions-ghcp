import Foundation
import VoiceCore

// The listener's remote input (VoiceCore's Remote.swift; specs/mac-bridge.md, step 6): run/remote.sock,
// a Unix socket the bridge connects to, one client at a time, sending one gesture per line, which
// Controller.swift's remoteLine runs as the controller's own. While Mac mode is on (run/remote/active,
// written by the bridge) and the bridge is connected, the listener's tones go back to it as cues.

var remoteSocketPath: String { "\(run)/remote.sock" }
var remoteLayoutPath: String { "\(run)/remote-layout.json" }
/// The visual server's socket (specs/mac-visual-mobile.md): a tap on a sidebar row arrives as
/// `{"tab":"<id>"}` (VoiceCore's focusTab), from the server's POST /focus. Its own socket, since the
/// bridge holds remote.sock, which serves one client at a time, while Mac mode is on.
var focusSocketPath: String { "\(run)/focus.sock" }

/// Mac mode: the bridge writes run/remote/active while the phone drives the desk, and removes it after.
func remoteActive() -> Bool { FileManager.default.fileExists(atPath: "\(run)/remote/active") }

/// A's mode, from config.local.sh's VA_A_MODE line (VoiceCore's aModeSetting; bin/va-a-mode writes
/// it), read at each A press so a switch needs no restart (specs/multi-segment-prompts.md, decision 31).
func currentAMode() -> AMode {
    aModeSetting((try? String(contentsOfFile: "\(mac)/config.local.sh", encoding: .utf8)) ?? "")
}

/// run/remote-layout.json, kept in step with A's mode: written at once, then looked at once a second
/// on its own queue and rewritten when the mode has changed, so the bridge serves the new `a_mode` to
/// the phone's Mac mode, which follows the Mac's mode (decision 31). A switch is logged.
final class LayoutWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "va-listen.layout")
    private var timer: DispatchSourceTimer?
    /// The mode last written; read and written only on `queue`.
    private var written: AMode?

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.0)
        timer.setEventHandler { [self] in check() }
        self.timer = timer
        timer.resume()
    }

    private func check() {
        let mode = currentAMode()
        guard mode != written else { return }
        guard (try? remoteLayout(aMode: mode).write(to: URL(fileURLWithPath: remoteLayoutPath), options: .atomic)) != nil else {
            return log(["event": "remote layout", "error": "couldn't write \(remoteLayoutPath)"])
        }
        if written != nil { log(["event": "a mode", "a_mode": mode.rawValue]) }
        written = mode
    }
}
let layoutWatch = LayoutWatch()

/// The socket: listening from `start`, one client at a time (the bridge), read on its own thread.
/// The socket file is the owner's only (a B hold allows a permission request).
final class RemoteSocket: @unchecked Sendable {
    private let lock = NSLock()
    /// The connected client, or -1. Guarded by `lock`, so a write never reaches a closed descriptor.
    private var client: Int32 = -1

    /// Listens at `path`, replacing a socket file left by an earlier listener, and hands each line a
    /// client sends to `onLine`, on the socket's thread, after `onConnect` at each client's connect
    /// (run/remote.sock's: A's draft state for the bridge, decision 20 of
    /// specs/multi-segment-prompts.md). Returns why it couldn't, or nil.
    func start(at path: String, onConnect: (() -> Void)? = nil, onLine: @escaping (String) -> Void) -> String? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return "socket path too long" }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }   // zero-filled after it
        let server = socket(AF_UNIX, SOCK_STREAM, 0)
        guard server >= 0 else { return "socket: \(String(cString: strerror(errno)))" }
        unlink(path)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(server, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard bound == 0, chmod(path, 0o600) == 0, listen(server, 1) == 0 else {
            let reason = String(cString: strerror(errno))
            close(server)
            return "listen: \(reason)"
        }
        Thread.detachNewThread { [self] in serve(server, onConnect, onLine) }
        return nil
    }

    /// Accepts a client, reads its lines until it hangs up, then waits for the next.
    private func serve(_ server: Int32, _ onConnect: (() -> Void)?, _ onLine: (String) -> Void) {
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let fd = accept(server, nil, nil)
            guard fd >= 0 else { Thread.sleep(forTimeInterval: 1); continue }
            var on: Int32 = 1   // a write to a client that has gone fails instead of ending the listener
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            lock.withLock { client = fd }
            onConnect?()
            var lines = LineBuffer()
            while true {
                let count = read(fd, &buffer, buffer.count)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { break }
                lines.append(Data(buffer[0..<count])).forEach(onLine)
            }
            lock.withLock { client = -1 }
            close(fd)
        }
    }

    /// Writes one line to the connected client without waiting. Returns whether a client took it.
    func write(line: String) -> Bool {
        lock.withLock {
            guard client >= 0 else { return false }
            let bytes = Array(line.utf8)
            return Darwin.send(client, bytes, bytes.count, MSG_DONTWAIT) == bytes.count
        }
    }
}

let remote = RemoteSocket()
/// run/focus.sock's: only read, so its `write` is never used.
let focusInput = RemoteSocket()

/// In Mac mode with the bridge connected, a tone goes to it as its cue (VoiceCore's RemoteCue), for
/// the phone to play, and the Mac plays nothing. With no client connected it plays on the Mac, so the
/// desk never goes silent. Returns whether it was sent.
func sentAsCue(_ cue: RemoteCue) -> Bool { remoteActive() && remote.write(line: remoteCueLine(cue)) }

/// A reminder or a landing is about to say this permission request, after which B and X answer it:
/// the pending file returned here goes to va-speak (speakArguments' spokenMark), which marks it as it
/// plays it, or in Mac mode once the phone starts saying it, since the speech there waits on the phone
/// behind what it is playing. So nothing it doesn't play is ever marked: while the speaker guard is on
/// (specs/controller-lock.md, D6) va-speak plays nothing, and a drop that stops a reminder it had
/// started unmarks it (its TRAPTERM). Until 2026-11-25 the listener marked it itself at the desk,
/// before va-speak ran, so a drop that cut a desk reminder left it answerable after the unlock.
func markSpokenWhenSaid(_ request: PermissionRequest) -> String? {
    request.spoken ? nil : requestFile(request)
}
