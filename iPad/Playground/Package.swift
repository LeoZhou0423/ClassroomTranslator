// swift-tools-version: 5.9
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "LingoClass",
    defaultLocalization: "zh-Hans",
    platforms: [.iOS("18.0")],
    products: [
        .iOSApplication(
            name: "LingoClass",
            targets: ["AppModule"],
            bundleIdentifier: "com.lingoclass.playground",
            displayVersion: "1.0",
            bundleVersion: "1",
            supportedDeviceFamilies: [.pad],
            supportedInterfaceOrientations: [.portrait, .portraitUpsideDown, .landscapeLeft, .landscapeRight],
            capabilities: [
                .microphone(purposeString: "使用麦克风实时转写课堂，可选择保留录音。"),
                .speechRecognition(purposeString: "将课堂语音转换为字幕。")
            ]
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: ".",
            resources: [
                .copy("Resources/AccentECAPA.mlpackage"),
                .copy("Resources/labels.json"),
                .process("Resources/zh-Hans.lproj")
            ]
        )
    ]
)
