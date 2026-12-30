"""Generate the dependency-free iPad Xcode project reproducibly (Python stdlib)."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAD = ROOT / "iPad"


def identifier(name: str) -> str:
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()


def serialize(value: object, level: int = 0) -> str:
    if isinstance(value, dict):
        return "{\n" + "".join(
            "\t" * (level + 1) + json.dumps(str(key)) + " = " + serialize(item, level + 1) + ";\n"
            for key, item in value.items()
        ) + "\t" * level + "}"
    if isinstance(value, list):
        return "(" + ", ".join(serialize(item, level) for item in value) + ")"
    return json.dumps(str(value))


def artifacts() -> dict[Path, bytes]:
    objects: dict[str, dict] = {}

    def add(object_name: str, isa: str, **fields: object) -> str:
        key = identifier(object_name)
        objects[key] = {"isa": isa, **fields}
        return key

    source_refs, build_refs = [], []
    shared = ROOT / "ClassroomTranslator"
    skip = {"RecordingTerminationDelegate.swift", "PunctuationService.swift", "StartupLog.swift",
            "SubtitleOverlay.swift", "ExportManager.swift"}
    paths = list((PAD / "Sources").glob("*.swift"))
    paths.extend(p for folder in ["Services", "Models", "Views"]
                 for p in (shared / folder).glob("*.swift") if p.name not in skip)
    for path in sorted(paths):
        relative = path.relative_to(PAD).as_posix() if path.is_relative_to(PAD) else "../" + path.relative_to(ROOT).as_posix()
        ref = add(relative, "PBXFileReference", lastKnownFileType="sourcecode.swift", path=relative, sourceTree="<group>")
        source_refs.append(ref)
        build_refs.append(add(relative + ":build", "PBXBuildFile", fileRef=ref))
    asset = add("assets", "PBXFileReference", lastKnownFileType="folder.assetcatalog", path="Assets.xcassets", sourceTree="<group>")
    asset_build = add("assets:build", "PBXBuildFile", fileRef=asset)
    app = add("app", "PBXFileReference", explicitFileType="wrapper.application", path="LingoClass-iPad.app", sourceTree="BUILT_PRODUCTS_DIR")
    products = add("products", "PBXGroup", children=[app], name="Products", sourceTree="<group>")
    group = add("rootgroup", "PBXGroup", children=source_refs + [asset, products], sourceTree="<group>")
    sources = add("sources", "PBXSourcesBuildPhase", buildActionMask="2147483647", files=build_refs, runOnlyForDeploymentPostprocessing="0")
    resources = add("resources", "PBXResourcesBuildPhase", buildActionMask="2147483647", files=[asset_build], runOnlyForDeploymentPostprocessing="0")
    frameworks = add("frameworks", "PBXFrameworksBuildPhase", buildActionMask="2147483647", files=[], runOnlyForDeploymentPostprocessing="0")
    project_configs, target_configs = [], []
    for name in ["Debug", "Release"]:
        project_configs.append(add("project:" + name, "XCBuildConfiguration", name=name, buildSettings={
            "SDKROOT": "iphoneos", "IPHONEOS_DEPLOYMENT_TARGET": "18.0", "SWIFT_VERSION": "5.0",
            "CLANG_ENABLE_MODULES": "YES", "SWIFT_OPTIMIZATION_LEVEL": "-Onone" if name == "Debug" else "-O",
            "DEBUG_INFORMATION_FORMAT": "dwarf" if name == "Debug" else "dwarf-with-dsym",
        }))
        target_configs.append(add("target:" + name, "XCBuildConfiguration", name=name, buildSettings={
            "PRODUCT_BUNDLE_IDENTIFIER": "com.lingoclass.nativepad", "PRODUCT_NAME": "$(TARGET_NAME)",
            "TARGETED_DEVICE_FAMILY": "2", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
            "SUPPORTS_MACCATALYST": "NO", "SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD": "NO",
            "INFOPLIST_FILE": "Info.plist", "CODE_SIGN_STYLE": "Automatic",
            "GENERATE_INFOPLIST_FILE": "NO", "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
            "SWIFT_EMIT_LOC_STRINGS": "YES", "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
        }))
    configs = add("projectconfigs", "XCConfigurationList", buildConfigurations=project_configs, defaultConfigurationIsVisible="0", defaultConfigurationName="Release")
    tconfigs = add("targetconfigs", "XCConfigurationList", buildConfigurations=target_configs, defaultConfigurationIsVisible="0", defaultConfigurationName="Release")
    target = add("target", "PBXNativeTarget", name="LingoClass-iPad", productName="LingoClass-iPad", productReference=app,
                 productType="com.apple.product-type.application", buildConfigurationList=tconfigs,
                 buildPhases=[sources, frameworks, resources], buildRules=[], dependencies=[])
    project = add("project", "PBXProject", attributes={"LastUpgradeCheck": "2600"},
                  buildConfigurationList=configs, compatibilityVersion="Xcode 14.0", developmentRegion="zh-Hans",
                  knownRegions=["zh-Hans", "en", "Base"], mainGroup=group, productRefGroup=products,
                  projectDirPath="", projectRoot="", targets=[target])
    document = {"archiveVersion": "1", "classes": {}, "objectVersion": "56", "objects": objects, "rootObject": project}
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.3">
 <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
  <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">
   <BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="LingoClass-iPad.app" BlueprintName="LingoClass-iPad" ReferencedContainer="container:LingoClass-iPad.xcodeproj"/>
  </BuildActionEntry>
 </BuildActionEntries></BuildAction>
 <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
  <BuildableProductRunnable runnableDebuggingMode="0"><BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="LingoClass-iPad.app" BlueprintName="LingoClass-iPad" ReferencedContainer="container:LingoClass-iPad.xcodeproj"/></BuildableProductRunnable>
 </LaunchAction>
 <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"/>
 <AnalyzeAction buildConfiguration="Debug"/>
 <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
'''
    icon = ROOT / "ClassroomTranslator/Resources/AppIcon.png"
    return {
        PAD / "LingoClass-iPad.xcodeproj/project.pbxproj": ("// !$*UTF8*$!\n" + serialize(document) + "\n").encode(),
        PAD / "LingoClass-iPad.xcodeproj/xcshareddata/xcschemes/LingoClass-iPad.xcscheme": scheme.encode(),
        PAD / "Assets.xcassets/Contents.json": b'{"info":{"author":"xcode","version":1}}\n',
        PAD / "Assets.xcassets/AppIcon.appiconset/Contents.json": b'{"images":[{"filename":"AppIcon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}\n',
        PAD / "Assets.xcassets/AppIcon.appiconset/AppIcon.png": icon.read_bytes(),
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    for path, data in artifacts().items():
        if args.check:
            if not path.exists() or path.read_bytes() != data:
                raise SystemExit(f"Generated artifact is stale: {path.relative_to(ROOT)}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    print("iPad project artifacts verified" if args.check else "iPad project generated")


if __name__ == "__main__":
    main()
