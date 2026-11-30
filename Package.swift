// swift-tools-version:5.9
// Builds and tests only the platform-independent core (SiteScan/Core): geometry,
// wall thickness pairing, material suggestion, AP analysis and the JSON/SVG/DXF
// exporters. The iOS app itself is built from SiteScan.xcodeproj.
//
//   swift test        (on a Mac, or Linux with a Swift toolchain)
import PackageDescription

let package = Package(
    name: "SiteScanCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [.library(name: "SiteScanCore", targets: ["SiteScanCore"])],
    targets: [
        .target(name: "SiteScanCore", path: "SiteScan/Core"),
        .testTarget(name: "SiteScanCoreTests", dependencies: ["SiteScanCore"], path: "Tests/SiteScanCoreTests"),
    ]
)
