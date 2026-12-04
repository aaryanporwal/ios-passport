// swift-tools-version:5.9
import PackageDescription

// ios-passport: reading the code on a passport's photo page with the camera, reading its chip, and
// packing what the chip said for your server to verify. See README.md.
let package = Package(
    name: "ios-passport",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "IOSPassport", targets: ["IOSPassport"]),
    ],
    dependencies: [
        // The chip protocol and its cryptography (BAC, PACE, chip and active authentication). Open source, MIT.
        // The one place its version is set.
        .package(url: "https://github.com/AndyQ/NFCPassportReader", exact: "3.0.1"),
    ],
    targets: [
        .target(
            name: "IOSPassport",
            dependencies: [
                // iPhone and iPad only: Macs have no NFC reader. Everything else here builds and tests on a Mac.
                .product(name: "NFCPassportReader", package: "NFCPassportReader", condition: .when(platforms: [.iOS])),
            ]),
        .testTarget(name: "IOSPassportTests", dependencies: ["IOSPassport"]),
    ]
)
