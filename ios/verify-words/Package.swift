// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "verify",
    platforms: [.macOS(.v14)],
    dependencies: [.package(url: "https://github.com/argmaxinc/WhisperKit", exact: "1.2.0")],
    targets: [.executableTarget(name: "verify", dependencies: [.product(name: "WhisperKit", package: "WhisperKit")])]
)
