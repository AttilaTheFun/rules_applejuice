// swift-tools-version: 6.2
// signature-check: rules_applejuice's release check, after rules_applecross's xcode_equivalence.py: an app built with
// rules_applejuice may differ from Xcode's on a Mac only by Icon Composer rasters (which xcode_equivalence.py
// --approximate-icon-rasters accepts) and the signatures over them. This says whether the rest does.
import PackageDescription

let package = Package(
    name: "signature-check",
    products: [.executable(name: "signature-check", targets: ["signature-check"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
    ],
    targets: [
        .target(name: "SignatureCheck"),
        .executableTarget(name: "signature-check", dependencies: [
            "SignatureCheck", .product(name: "ArgumentParser", package: "swift-argument-parser"),
        ]),
        .testTarget(name: "SignatureCheckTests", dependencies: ["SignatureCheck"]),
    ]
)
