// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "FramePacingKit",
    platforms: [.macOS(.v14)],
    products: [.library(name:"FramePacingKit",targets:["FramePacingKit"])],
    targets: [.target(name:"FramePacingKit")])
