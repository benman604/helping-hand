// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "HelpingHand",
    platforms: [.macOS("15.2")],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", from: "1.0.0")
    ],
    targets: [
        // The menu bar app.
        .executableTarget(name: "HelpingHand", dependencies: ["HelpingHandBridge"]),
        // Started by Claude Code. Passes tool calls to the app.
        .executableTarget(
            name: "helping-hand-mcp",
            dependencies: ["HelpingHandBridge", .product(name: "MCP", package: "swift-sdk")]),
        // Messages and socket code shared by the two.
        .target(name: "HelpingHandBridge"),
    ],
    swiftLanguageModes: [.v5]
)
