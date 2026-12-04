import Foundation
import Testing
@testable import VoiceCore

@Test func theRecordingMarkerRoundTrips() throws {
    let marker = RecordingMarker(pid: 4242, button: .start, at: 1794504484.25)
    #expect(RecordingMarker.parse(marker.encoded()) == marker)
    // The zsh side reads the pid with jq: a plain number under "pid".
    let object = try #require(try JSONSerialization.jsonObject(with: marker.encoded()) as? [String: Any])
    #expect(object["pid"] as? Int == 4242)
    #expect(object["button"] as? String == "START")
}

@Test func aBrokenRecordingMarkerIsNone() {
    #expect(RecordingMarker.parse(Data()) == nil)
    #expect(RecordingMarker.parse(Data("{\"button\":\"A\",\"at\":1}".utf8)) == nil)          // no pid
    #expect(RecordingMarker.parse(Data("{\"pid\":1,\"button\":\"A\",\"at\":1}".utf8)) == nil)   // launchd
    #expect(RecordingMarker.parse(Data("{\"pid\":9,\"button\":\"Q\",\"at\":1}".utf8)) == nil)   // no such button
}

@Test func theQueueHoldRoundTripsAndEnds() {
    let hold = QueueHold(pid: 4242, until: 1794504486.5)
    #expect(QueueHold.parse(hold.encoded()) == hold)
    #expect(QueueHold.parse(Data("{\"pid\":4242,\"until\":1794504486}".utf8)) == QueueHold(pid: 4242, until: 1794504486))
    #expect(QueueHold.parse(Data("{\"pid\":4242}".utf8)) == nil)
    let listener = "/Users/user/dev/personal/voice-actions/mac/build/release/va-listen"
    #expect(hold.isLive(command: listener, now: 1794504485))
    #expect(!hold.isLive(command: listener, now: 1794504486.5))   // its time is up
    #expect(!hold.isLive(command: nil, now: 1794504485))          // the listener has gone
}

@Test func anUnspokenRequestIsNotAnswered() throws {
    let unspoken = try #require(PermissionRequest.parse(Data(
        #"{"nonce":"n1","session":"supa-a","text":"t","at":1,"pid":42,"spoken":false}"#.utf8)))
    #expect(requestToAnswer(front: "supa-a", [unspoken]) == nil)   // R and X say it instead (a reminder)
    let spoken = try #require(PermissionRequest.parse(Data(
        #"{"nonce":"n1","session":"supa-a","text":"t","at":1,"pid":42,"spoken":true}"#.utf8)))
    #expect(requestToAnswer(front: "supa-a", [spoken]) == spoken)
    // A file without the field: spoken.
    #expect(PermissionRequest.parse(Data(#"{"nonce":"n1","session":"supa-a","text":"t","pid":42}"#.utf8))?.spoken == true)
}

@Test func aRecordingMarkerIsLiveOnlyWhileItsListenerRuns() {
    #expect(RecordingMarker.isLive(command: "/Users/user/dev/personal/voice-actions/mac/build/release/va-listen"))
    #expect(!RecordingMarker.isLive(command: nil))                      // the listener has gone
    #expect(!RecordingMarker.isLive(command: "/bin/zsh -f some/script"))   // its pid now runs something else
    #expect(!RecordingMarker.isLive(command: "/Users/user/dev/personal/voice-actions/mac/build/release/va-record /tmp/take.wav"))
}
