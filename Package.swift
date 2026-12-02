// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Squelchbox",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Squelchbox", targets: ["Squelchbox"]),
        .executable(name: "sqrender", targets: ["sqrender"]),
    ],
    targets: [
        .target(name: "SQDSP"),
        .target(name: "SquelchCore", dependencies: ["SQDSP"]),
        .executableTarget(name: "Squelchbox", dependencies: ["SquelchCore", "SQDSP"]),
        .executableTarget(name: "sqrender", dependencies: ["SquelchCore", "SQDSP"]),
    ]
)
