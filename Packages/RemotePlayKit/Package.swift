// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "RemotePlayKit",
    platforms: [
        .iOS("26.0"),
        .macOS("26.0"),
    ],
    products: [
        .library(name: "RemotePlayKit", targets: ["RemotePlayKit"]),
    ],
    targets: [
        // bitcoin-core/secp256k1 v0.8.0, MIT, vendored unmodified (Sources/CSecp256k1/VENDORED.txt, ADR 0004).
        // Only ECDH on secp256k1 is used, for the stream key exchange (S-011 crypto.md 2).
        .target(
            name: "CSecp256k1",
            exclude: ["COPYING", "VENDORED.txt"],
            sources: ["src/secp256k1.c", "src/precomputed_ecmult.c", "src/precomputed_ecmult_gen.c"],
            publicHeadersPath: "include",
            cSettings: [.define("ENABLE_MODULE_ECDH", to: "1"), .unsafeFlags(["-w"])] // vendored code: no warnings
        ),
        .target(
            name: "RemotePlayKit",
            dependencies: ["CSecp256k1"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "RemotePlayKitTests",
            dependencies: ["RemotePlayKit"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
