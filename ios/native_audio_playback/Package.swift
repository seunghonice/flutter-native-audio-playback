// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "native_audio_playback",
    platforms: [
        .iOS(.v15),
    ],
    products: [
        .library(name: "native-audio-playback", targets: ["native_audio_playback"]),
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
    ],
    targets: [
        .target(
            name: "native_audio_playback",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
            ]
        ),
    ]
)
