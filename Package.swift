// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ForceQuitHUD",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ForceQuitHUDCore",
            targets: ["ForceQuitHUDCore"]
        ),
        .executable(
            name: "ForceQuitHUD",
            targets: ["ForceQuitHUD"]
        )
    ],
    targets: [
        .target(
            name: "ForceQuitHUDCore"
        ),
        .executableTarget(
            name: "ForceQuitHUD",
            dependencies: ["ForceQuitHUDCore"]
        ),
        .testTarget(
            name: "ForceQuitHUDTests",
            dependencies: ["ForceQuitHUDCore"]
        )
    ]
)
