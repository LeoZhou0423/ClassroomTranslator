// swift-tools-version: 5.9
import PackageDescription
import Foundation

let classifier = "Resources/AccentECAPA.mlpackage"
let modelResources: [Resource] = FileManager.default.fileExists(atPath: "ClassroomTranslator/" + classifier)
    ? [.copy(classifier)] : []

let package = Package(
    name: "ClassroomTranslator",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ClassroomTranslator", targets: ["ClassroomTranslator"])
    ],
    targets: [
        .executableTarget(
            name: "ClassroomTranslator",
            path: "ClassroomTranslator",
            resources: modelResources + [
                .copy("Resources/labels.json"),
                .process("Resources/zh-Hans.lproj"),
                .copy("Resources/AppIcon.png")
            ]
        ),
        .testTarget(name: "ClassroomTranslatorTests", dependencies: ["ClassroomTranslator"])
    ]
)
