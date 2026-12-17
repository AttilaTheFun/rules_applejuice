// swift-tools-version: 6.2
// unxip: an Xcode .xip unpacked on Linux (or macOS) without Apple's tools, streamed: xar -> pbzx (xz chunks) -> cpio.
// rules_applejuice's module extension runs it on the user's own xip, after Bazel has checked its sha256.
import PackageDescription

let package = Package(
    name: "unxip",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "unxip", targets: ["unxip"])],
    targets: [
        .systemLibrary(name: "CLzma", providers: [.apt(["liblzma-dev"]), .brew(["xz"])]),
        .systemLibrary(name: "CZlib", providers: [.apt(["zlib1g-dev"]), .brew(["zlib"])]),
        .target(name: "XipKit", dependencies: ["CLzma", "CZlib"]),
        .executableTarget(name: "unxip", dependencies: ["XipKit"]),
        .testTarget(name: "XipKitTests", dependencies: ["XipKit", "CLzma", "CZlib"]),
    ]
)
