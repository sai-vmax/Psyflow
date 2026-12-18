// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "psyFlow",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "psyFlow", targets: ["psyFlow"])
    ],
    dependencies: [
        // On-device speech recognition (Cohere Transcribe, Parakeet) on Core ML.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", from: "0.18.7"),
        // Update checks and installs from the GitHub releases appcast.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
    ],
    targets: [
        .executableTarget(
            name: "psyFlow",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "Sparkle", package: "Sparkle")
            ],
            path: "Sources/psyFlow",
            // Swift 5 language mode: pragmatic, avoids strict-concurrency churn while building out.
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // XCTest unit tests over the pure app logic (`@testable import psyFlow`). Run: `swift test`.
        // Works now that full Xcode is installed (provides macOS XCTest). The headless `--selftest`
        // runner remains for the real Parakeet + llama.cpp integration smoke test.
        .testTarget(
            name: "psyFlowTests",
            dependencies: ["psyFlow"],
            path: "Tests/psyFlowTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
