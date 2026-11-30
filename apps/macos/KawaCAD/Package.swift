// swift-tools-version: 5.9

import Foundation
import PackageDescription

let includeLiveCoreTests =
    ProcessInfo.processInfo.environment["LEATHER_ENABLE_LIVE_CORE_TESTS"] == "1"

let package = Package(
    name: "KawaCAD",
    defaultLocalization: "ja",
    platforms: [
        .macOS("27.0")
    ],
    products: [
        .executable(name: "KawaCAD", targets: ["KawaCADApp"])
    ],
    targets: [
        .target(
            name: "KawaCADOutput",
            path: "Sources/KawaCADOutput",
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "KawaCADApp",
            dependencies: [
                "KawaCADOutput"
            ],
            path: "Sources/KawaCADApp",
            resources: [
                .process("Resources")
            ]
        ),
        .testTarget(
            name: "KawaCADAppTests",
            dependencies: [
                "KawaCADApp",
                "KawaCADOutput"
            ],
            path: "Tests/KawaCADAppTests",
            exclude: includeLiveCoreTests ? [] : [
                "EditorLiveTests.swift"
            ]
        )
    ]
)
