// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ZoomReel",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ZoomReel", targets: ["ZoomReel"])],
    targets: [.executableTarget(name: "ZoomReel")]
)
