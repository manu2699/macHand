// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "AndMac",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "AndMacCore", targets: ["AndMacCore"]),
        .executable(name: "AndMacApp", targets: ["AndMacApp"]),
        .executable(name: "andmac-probe", targets: ["andmac-probe"]),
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
        .executableTarget(
            name: "AndMacApp", dependencies: ["AndMacCore"],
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
            name: "AndMacCoreTests", dependencies: ["AndMacCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
