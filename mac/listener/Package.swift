// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "listener",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic, tested without a microphone or a controller.
        .target(name: "VoiceCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "va-listen", dependencies: ["VoiceCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        // Where speech would play now, for va-speak's lead.
        .executableTarget(name: "va-output", dependencies: ["VoiceCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        // One take's recording, in its own process, so a CoreAudio crash loses only that take.
        .executableTarget(name: "va-record", dependencies: ["VoiceCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
