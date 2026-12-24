#!/usr/bin/env python3
"""Generate the minimal Xcode project for the VBA-M iOS prototype."""
from pathlib import Path

ROOT = Path(__file__).resolve().parent
PROJECT = ROOT / "VBAmiOS.xcodeproj"
if not PROJECT.exists():
    PROJECT.mkdir(parents=True)

counter = 0
def oid():
    global counter
    counter += 1
    return f"AA{counter:022X}"

project_id = oid()
main_group = oid()
products_group = oid()
target_id = oid()
project_config_list = oid()
target_config_list = oid()
debug_project = oid()
release_project = oid()
debug_target = oid()
release_target = oid()
sources_phase = oid()
frameworks_phase = oid()
resources_phase = oid()

files = {}
def add_file(path, file_type, name=None):
    ident = oid()
    files[path] = (ident, file_type, name or Path(path).name)
    return ident

swift_files = [
    "VBAmiOS/VBAmApp.swift",
    "VBAmiOS/ContentView.swift",
    "VBAmiOS/EmulatorEngine.swift",
    "VBAmiOS/EmulatorScreen.swift",
    "VBAmiOS/FrameStore.swift",
    "VBAmiOS/Renderer.swift",
    "VBAmiOS/ControlsView.swift",
    "VBAmiOS/RomPicker.swift",
    "VBAmiOS/OrientationController.swift",
    "VBAmiOS/ZipArchive.swift",
    "VBAmiOS/SaveTransfer.swift",
    "VBAmiOS/LegalView.swift",
    "VBAmiOS/MigrationView.swift",
    "VBAmiOS/Localization.swift",
]
for f in swift_files:
    add_file(f, "sourcecode.swift")
add_file("VBAmiOS/Shaders.metal", "file.metal")
add_file("VBAmBridge.mm", "sourcecode.cpp.objcpp")
add_file("VBAmBridge.h", "sourcecode.c.h")
add_file("VBAmiOS/VBAmiOS-Bridging-Header.h", "sourcecode.c.h")
add_file("VBAmiOS/Info.plist", "text.plist.xml")
add_file("VBAmiOS/VBAmiOS.entitlements", "text.plist.xml")
add_file("VBAmiOS/LICENSE.txt", "text.plain")
add_file("VBAmiOS/Assets.xcassets", "folder.assetcatalog")
# Bundled localization folders (copied as <lang>.lproj/Localizable.strings).
LOCALIZATION_DIRS = [
    "VBAmiOS/zh-Hans.lproj",
    "VBAmiOS/zh-Hant.lproj",
    "VBAmiOS/en.lproj",
    "VBAmiOS/ja.lproj",
]
for d in LOCALIZATION_DIRS:
    add_file(d, "folder")
# Bundled resources (compiled by actool, not copied).
RESOURCE_FILES = ["VBAmiOS/Assets.xcassets", "VBAmiOS/LICENSE.txt"] + LOCALIZATION_DIRS
product_id = oid()
product_name = "VBAmiOS.app"
files["__product__"] = (product_id, "wrapper.application", product_name)

build_files = []
source_refs = []
for path in swift_files + ["VBAmiOS/Shaders.metal", "VBAmBridge.mm"]:
    bf = oid()
    build_files.append((bf, files[path][0]))
    source_refs.append(bf)

resource_refs = []
for path in RESOURCE_FILES:
    bf = oid()
    build_files.append((bf, files[path][0]))
    resource_refs.append(bf)

header_paths = [
    "$(SRCROOT)",
    "$(SRCROOT)/..",
    "$(SRCROOT)/../src",
    "$(SRCROOT)/../src/core",
    "$(SRCROOT)/../build-ios-sim/generated",
    "$(SRCROOT)/../third_party/include",
    "$(SRCROOT)/../third_party/include/nonstd",
]
device_library_paths = ["$(SRCROOT)/../build-ios/src/core"]
simulator_library_paths = ["$(SRCROOT)/../build-ios-sim/src/core"]

def pbx_list(items, indent="\t\t\t"):
    if not items:
        return "()"
    return "(\n" + "".join(f"{indent}\"{x}\",\n" for x in items) + "\t\t)"

common_project = {
    "ALWAYS_SEARCH_USER_PATHS": "NO",
    "CLANG_CXX_LANGUAGE_STANDARD": '"c++17"',
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "CODE_SIGNING_ALLOWED": "YES",
    "CODE_SIGN_STYLE": "Automatic",
    "COPY_PHASE_STRIP": "NO",
    "DEVELOPMENT_TEAM": "A4R8Y57A3T",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "HEADER_SEARCH_PATHS": pbx_list(header_paths),
    "IPHONEOS_DEPLOYMENT_TARGET": "16.0",
    '"LIBRARY_SEARCH_PATHS[sdk=iphoneos*]"': pbx_list(device_library_paths),
    '"LIBRARY_SEARCH_PATHS[sdk=iphonesimulator*]"': pbx_list(simulator_library_paths),
    "ONLY_ACTIVE_ARCH": "YES",
    "OTHER_LDFLAGS": pbx_list(["-lz", "-ObjC", "-framework", "AudioToolbox",
                  "-framework", "AVFoundation", "-lvbam-core"]),
    "SUPPORTED_PLATFORMS": '"iphoneos iphonesimulator"',
    "SWIFT_OBJC_BRIDGING_HEADER": '"$(SRCROOT)/VBAmiOS/VBAmiOS-Bridging-Header.h"',
    "SWIFT_VERSION": "5.0",
    "TARGETED_DEVICE_FAMILY": '"1,2"',
}
debug_project_settings = dict(common_project, **{
    "DEBUG_INFORMATION_FORMAT": "dwarf",
    "ENABLE_TESTABILITY": "YES",
    "GCC_OPTIMIZATION_LEVEL": "0",
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG",
    "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"',
})
release_project_settings = dict(common_project, **{
    "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"',
    "SWIFT_COMPILATION_MODE": "wholemodule",
    "SWIFT_OPTIMIZATION_LEVEL": '"-O"',
})

def settings_block(settings, indent="\t\t\t"):
    return "\n".join(f"{indent}{k} = {v};" for k, v in settings.items())

lines = []
w = lines.append

w("// !$*UTF8*$!")
w("{")
w("\tarchiveVersion = 1;")
w("\tclasses = {")
w("\t};")
w("\tobjectVersion = 56;")
w("\tobjects = {")

w(f"\t\t{project_id} = {{")
w("\t\t\tisa = PBXProject;")
w("\t\t\tattributes = {")
w("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
w("\t\t\t\tLastUpgradeCheck = 2700;")
w("\t\t\t};")
w(f"\t\t\tbuildConfigurationList = {project_config_list};")
w(f"\t\t\tmainGroup = {main_group};")
w("\t\t\tproductRefGroup = " + products_group + ";")
w("\t\t\tprojectDirPath = \"\";")
w("\t\t\tprojectRoot = \"\";")
w(f"\t\t\ttargets = ({target_id},);")
w("\t\t};")

w(f"\t\t{target_id} = {{")
w("\t\t\tisa = PBXNativeTarget;")
w(f"\t\t\tbuildConfigurationList = {target_config_list};")
w(f"\t\t\tbuildPhases = ({sources_phase}, {frameworks_phase}, {resources_phase},);")
w("\t\t\tbuildRules = ();")
w("\t\t\tdependencies = ();")
w("\t\t\tname = VBAmiOS;")
w(f"\t\t\tproductName = VBAmiOS;")
w(f"\t\t\tproductReference = {product_id};")
w("\t\t\tproductType = \"com.apple.product-type.application\";")
w("\t\t};")

for bf, ref in build_files:
    w(f"\t\t{bf} = {{")
    w("\t\t\tisa = PBXBuildFile;")
    w(f"\t\t\tfileRef = {ref};")
    w("\t\t};")

w(f"\t\t{sources_phase} = {{")
w("\t\t\tisa = PBXSourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (" + ", ".join(source_refs) + ",);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")

w(f"\t\t{frameworks_phase} = {{")
w("\t\t\tisa = PBXFrameworksBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = ();")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")

w(f"\t\t{resources_phase} = {{")
w("\t\t\tisa = PBXResourcesBuildPhase;")
w("\t\t\tbuildActionMask = 2147483647;")
w("\t\t\tfiles = (" + ", ".join(resource_refs) + ",);")
w("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
w("\t\t};")

# Groups
w(f"\t\t{main_group} = {{")
w("\t\t\tisa = PBXGroup;")
w("\t\t\tchildren = (" + ", ".join(files[p][0] for p in files if p != "__product__") + ", " + products_group + ",);")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")

w(f"\t\t{products_group} = {{")
w("\t\t\tisa = PBXGroup;")
w(f"\t\t\tchildren = ({product_id},);")
w("\t\t\tname = Products;")
w("\t\t\tsourceTree = \"<group>\";")
w("\t\t};")

for path, (ident, file_type, name) in files.items():
    w(f"\t\t{ident} = {{")
    w("\t\t\tisa = PBXFileReference;")
    if path == "__product__":
        w("\t\t\texplicitFileType = wrapper.application;")
        w(f"\t\t\tincludeInIndex = 0;")
        w(f"\t\t\tpath = {name};")
        w("\t\t\tsourceTree = BUILT_PRODUCTS_DIR;")
    else:
        w(f"\t\t\tlastKnownFileType = {file_type};")
        w(f"\t\t\tpath = \"{path}\";")
        w("\t\t\tsourceTree = \"<group>\";")
    w("\t\t};")

w(f"\t\t{project_config_list} = {{")
w("\t\t\tisa = XCConfigurationList;")
w(f"\t\t\tbuildConfigurations = ({debug_project}, {release_project},);")
w("\t\t\tdefaultConfigurationIsVisible = 0;")
w(f"\t\t\tdefaultConfigurationName = Debug;")
w("\t\t};")

w(f"\t\t{target_config_list} = {{")
w("\t\t\tisa = XCConfigurationList;")
w(f"\t\t\tbuildConfigurations = ({debug_target}, {release_target},);")
w("\t\t\tdefaultConfigurationIsVisible = 0;")
w(f"\t\t\tdefaultConfigurationName = Debug;")
w("\t\t};")

target_common = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "CODE_SIGN_ENTITLEMENTS": '"$(SRCROOT)/VBAmiOS/VBAmiOS.entitlements"',
    "CURRENT_PROJECT_VERSION": "1",
    "GENERATE_INFOPLIST_FILE": "NO",
    "INFOPLIST_FILE": '"$(SRCROOT)/VBAmiOS/Info.plist"',
    "MARKETING_VERSION": "0.1",
    "PRODUCT_BUNDLE_IDENTIFIER": '"com.recobox.gba"',
    "PRODUCT_NAME": '"$(TARGET_NAME)"',
}
w(f"\t\t{debug_project} = {{")
w("\t\t\tisa = XCBuildConfiguration;")
w("\t\t\tbuildSettings = {")
w(settings_block(debug_project_settings))
w("\t\t\t};")
w("\t\t\tname = Debug;")
w("\t\t};")

w(f"\t\t{release_project} = {{")
w("\t\t\tisa = XCBuildConfiguration;")
w("\t\t\tbuildSettings = {")
w(settings_block(release_project_settings))
w("\t\t\t};")
w("\t\t\tname = Release;")
w("\t\t};")

for ident, name in [(debug_target, "Debug"), (release_target, "Release")]:
    w(f"\t\t{ident} = {{")
    w("\t\t\tisa = XCBuildConfiguration;")
    w("\t\t\tbuildSettings = {")
    w(settings_block(target_common))
    w("\t\t\t};")
    w(f"\t\t\tname = {name};")
    w("\t\t};")

w("\t};")
w(f"\trootObject = {project_id};")
w("}")

(PROJECT / "project.pbxproj").write_text("\n".join(lines) + "\n")
print(f"Generated {PROJECT / 'project.pbxproj'}")
