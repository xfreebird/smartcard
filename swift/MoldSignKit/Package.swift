// swift-tools-version:5.9
import PackageDescription

// The iPhone PACE implementation needs arbitrary EC point operations, which CryptoKit does
// not expose. Keep the protocol in our code and use OpenSSL only for its primitives.
#if os(macOS)
let ceiDependencies: [Package.Dependency] = [
    .package(url: "https://github.com/krzyzanowskim/OpenSSL-Package.git", exact: "3.6.5000")
]
let ceiCryptoDependencies: [Target.Dependency] = [
    .product(name: "OpenSSL", package: "openssl-package", condition: .when(platforms: [.macOS, .iOS]))
]
let hubTestTargets: [Target] = [
    .target(name: "HUBTestPeer", dependencies: ceiCryptoDependencies, path: "Tests/HUBTestPeer")
]
let hubTestDependencies: [Target.Dependency] = ["HUBTestPeer"]
#else
let ceiDependencies: [Package.Dependency] = []
let ceiCryptoDependencies: [Target.Dependency] = []
let hubTestTargets: [Target] = []
let hubTestDependencies: [Target.Dependency] = []
#endif

let package = Package(
    name: "MoldSign",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "MoldSignKit", targets: ["MoldSignKit"]),
        .executable(name: "esemnbun", targets: ["moldsign"]),   // public name (docs/10 §0.2b); codename target
    ],
    dependencies: ceiDependencies,
    targets: [
        .target(name: "CEICrypto", dependencies: ceiCryptoDependencies,
                path: "Sources/CEICrypto",
                cSettings: [.define("ESB_CEI_APPLE_FRAMEWORK", .when(platforms: [.macOS, .iOS]))],
                linkerSettings: [.linkedLibrary("crypto", .when(platforms: [.linux]))]),
        // C shims: PC/SC (macOS PCSC.framework, Linux pcsc-lite) + AES-256/CMAC (CommonCrypto on Apple,
        // OpenSSL libcrypto on Linux) + OpenSSL digests/RSA/TLS helpers for Linux (LNX-01…05)
        .target(
            name: "CPCSC",
            path: "Sources/CPCSC",
            cSettings: [
                // pcsc-lite's <PCSC/winscard.h> includes <pcsclite.h> relative to this directory
                .unsafeFlags(["-I/usr/include/PCSC"], .when(platforms: [.linux])),
            ],
            linkerSettings: [
                .linkedFramework("PCSC", .when(platforms: [.macOS])),
                .linkedFramework("Security", .when(platforms: [.macOS, .iOS])),
                .linkedLibrary("pcsclite", .when(platforms: [.linux])),
                .linkedLibrary("ssl", .when(platforms: [.linux])),
                .linkedLibrary("crypto", .when(platforms: [.linux])),
                .linkedLibrary("z", .when(platforms: [.linux])),
            ]
        ),
        // The reverse-engineered core: card driver, secure messaging, PAdES/XAdES, validation, bridge
        .target(
            name: "MoldSignKit",
            dependencies: ["CPCSC", "CEICrypto"],
            path: "Sources/MoldSignKit",
            resources: [.copy("Resources/PDFStamp"), .copy("Resources/OpenSSL-LICENSE.txt"),
                        .copy("Resources/THIRD-PARTY-NOTICES.txt"), .copy("Resources/RO-CEI-root.der"),
                        .copy("Resources/RO-CEI-sub.der")],
            swiftSettings: [
                // Linux implementations: OpenSSL crypto/RSA/TLS, POSIX sockets (also usable on macOS for tests,
                // see scripts/test-portable-macos.sh)
                .define("MOLDSIGN_PORTABLE", .when(platforms: [.linux])),
            ],
            linkerSettings: [
                .linkedFramework("CryptoTokenKit", .when(platforms: [.macOS, .iOS])),
            ]
        ),
        // CLI (formerly the MoldSignMac executable); macOS + Linux (spec/cli.md)
        .executableTarget(
            name: "moldsign",
            dependencies: ["MoldSignKit"],
            path: "Sources/moldsign",
            linkerSettings: [
                // ATS exceptions for the HTTP-only MD PKI endpoints (TSA, OCSP, CRL)
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist"
                ], .when(platforms: [.macOS]))
            ]
        ),
        .testTarget(
            name: "MoldSignKitTests",
            dependencies: ["MoldSignKit", "CPCSC"] + hubTestDependencies,
            path: "Tests/MoldSignKitTests",
            resources: [.copy("Fixtures")]
        ),
    ] + hubTestTargets
)
