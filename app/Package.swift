// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HelpingHand",
    platforms: [.macOS("15.2")],
    targets: [.executableTarget(name: "HelpingHand")],
    swiftLanguageModes: [.v5]
)
