"""Create a standalone App Playground from the actual Xcode target and classifier."""
import argparse
from pathlib import Path
import shutil
from zipfile import ZipFile, ZIP_DEFLATED
import re

root = Path(__file__).resolve().parents[1]
args = argparse.ArgumentParser()
args.add_argument("output", type=Path)
args.add_argument("--model", type=Path, default=root / "ClassroomTranslator/Resources/AccentECAPA.mlpackage")
options = args.parse_args()
project = root / "iPad/LingoClass-iPad.xcodeproj/project.pbxproj"
dest = options.output / "LingoClass.swiftpm"
dest.mkdir(parents=True, exist_ok=False)
shutil.copyfile(root / "iPad/Playground/Package.swift", dest / "Package.swift")
paths = re.findall(r'"path" = "([^"]+\.swift)";', project.read_text(encoding="utf-8"))
assert len(paths) >= 30 and len(set(Path(p).name for p in paths)) == len(paths)
for path in paths:
    source = (root / "iPad" / path).resolve()
    assert source.is_relative_to(root)
    if source.name == "AppResourceBundle.swift":
        (dest / source.name).write_text("import Foundation\nextension Bundle { static let lingoResources: Bundle = .main }\n", encoding="utf-8")
    elif source.name == "BundledMLModelLoader.swift":
        loader = source.read_text(encoding="utf-8").replace('subdirectory: "Resources"', 'subdirectory: "AccentAssets"')
        (dest / source.name).write_text(loader, encoding="utf-8")
    else:
        shutil.copyfile(source, dest / source.name)
resources = dest / "Resources"
resources.mkdir()
assets = root / "ClassroomTranslator/Resources"
shutil.copyfile(assets / "labels.json", resources / "labels.json")
shutil.copytree(assets / "zh-Hans.lproj", resources / "zh-Hans.lproj")
assert (options.model / "Data/com.apple.CoreML/weights/weight.bin").stat().st_size > 40000000
shutil.copytree(options.model, resources / "AccentAssets" / "AccentECAPA.mlpackage")
with ZipFile(dest.with_suffix(".swiftpm.zip"), "w", ZIP_DEFLATED) as archive:
    for entry in sorted(dest.rglob("*")):
        if entry.is_file():
            archive.write(entry, entry.relative_to(dest.parent).as_posix())
print(f"{len(paths)} app sources in {dest}")
