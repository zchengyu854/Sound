// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BreezeVoice",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BreezeVoice", targets: ["BreezeVoice"])
    ],
    targets: [
        .executableTarget(
            name: "BreezeVoice",
            path: "Sources/BreezeVoice",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Speech"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(name: "BreezeVoiceTests", dependencies: ["BreezeVoice"])
    ]
)
