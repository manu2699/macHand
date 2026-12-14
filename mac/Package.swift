// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AndMac",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AndMacCore", targets: ["AndMacCore"]),
        .executable(name: "AndMacApp", targets: ["AndMacApp"]),
        .executable(name: "andmac-probe", targets: ["andmac-probe"]),
        .executable(name: "MacDropShare", targets: ["MacDropShare"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", from: "1.28.0"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/apple/swift-certificates.git", from: "1.5.0"),
    ],
    targets: [
        .target(
            name: "AndMacCore",
            dependencies: [
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
                .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "X509", package: "swift-certificates"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Wire format between the share extension and the app (009): no dependencies, so the extension stays tiny.
        .target(name: "MacDropShared", swiftSettings: [.swiftLanguageMode(.v5)]),
        // The Share menu entry (009). An .appex is an executable whose entry point is NSExtensionMain; build-app.sh
        // puts it in MacHands.app/Contents/PlugIns and signs it.
        .executableTarget(
            name: "MacDropShare", dependencies: ["MacDropShared"],
            exclude: ["Info.plist"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]
        ),
        .executableTarget(
            name: "AndMacApp", dependencies: ["AndMacCore", "MacDropShared"],
            exclude: ["Info.plist"],
            swiftSettings: [.swiftLanguageMode(.v5)],
            // No app bundle yet: embed the plist (Local Network usage text) in the binary.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                           "-Xlinker", "\(Context.packageDirectory)/Sources/AndMacApp/Info.plist"])]
        ),
        .executableTarget(
            name: "andmac-probe", dependencies: ["AndMacCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "AndMacCoreTests", dependencies: ["AndMacCore", "MacDropShared"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
