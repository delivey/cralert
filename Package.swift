// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "CrAlert",
    platforms: [.macOS(.v26)],
    targets: [.executableTarget(name: "CrAlert", swiftSettings: [.swiftLanguageMode(.v5)])]
)
