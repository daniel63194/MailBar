// swift-tools-version:5.9
// The app itself is built by build.sh (it needs a bundle, a signature and the Mail scripts).
// This package exists for the tests:  swift test
import PackageDescription

let package = Package(
    name: "MailBar",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "MailBar", path: "Sources"),
        .testTarget(name: "MailBarTests", dependencies: ["MailBar"], path: "Tests/MailBarTests"),
    ]
)
