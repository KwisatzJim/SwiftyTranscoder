// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SwiftyTranscoderCoreTests",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "SwiftyTranscoderCore",
            path: "SwiftyTranscoder",
            exclude: ["App", "Views", "Assets.xcassets",
                      "Services/BatchNotificationService.swift", "Services/CommandLineRunner.swift",
                      "Services/RestorationPreviewController.swift"],
            sources: ["Models", "Services/VideoConversionCommand.swift",
                      "Services/VideoConversionController.swift", "Services/MediaProbe.swift"]
        ),
        .testTarget(
            name: "SwiftyTranscoderCoreTests",
            dependencies: ["SwiftyTranscoderCore"]
        )
    ]
)
