#!/usr/bin/env python3
"""生成 dsh-duo.xcodeproj/project.pbxproj。

新增 Swift 文件后重跑本脚本即可，避免手改 pbxproj。
参考 DuoRemote 的写法：手写 24 位 hex ID，按目录分组。
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJ = ROOT / "dsh-duo.xcodeproj" / "project.pbxproj"
TEAM = "6Z56UQ4ZJN"
BUNDLE = "com.migor.dshduo"
DEPLOY = "27.2"
SWIFT_VERSION = "5.0"  # 对齐 dsh-go：原生层按 Swift 5 并发语义编译

# App/Core/Bridge 层显式列出（顺序稳定，便于审阅）。
# DshDuoNative 自动扫描目录：从 dsh-Go 搬入文件时无需手改这里，重跑脚本即可。
GROUPS = {
    "DshDuoApp": sorted(
        str(p.relative_to(ROOT / "Sources" / "DshDuoApp"))
        for p in (ROOT / "Sources" / "DshDuoApp").rglob("*.swift")
    ),
    "DshDuoBridge": sorted(
        str(p.relative_to(ROOT / "Sources" / "DshDuoBridge"))
        for p in (ROOT / "Sources" / "DshDuoBridge").rglob("*.swift")
    ),
    "DshDuoCore": ["Models.swift"],
    "DshDuoNative": sorted(
        str(p.relative_to(ROOT / "Sources" / "DshDuoNative"))
        for p in (ROOT / "Sources" / "DshDuoNative").rglob("*.swift")
    ),
}

SWIFT_FILES = [
    (group, rel)
    for group, files in GROUPS.items()
    for rel in files
]


def ref_id(i: int) -> str:
    return f"AB{i:024X}"


def build_id(i: int) -> str:
    return f"AC{i:024X}"


ids = {(g, r): (ref_id(i + 1), build_id(i + 1)) for i, (g, r) in enumerate(SWIFT_FILES)}
ASSET_REF = "AA0000000000000000000010"
ASSET_BUILD = "AA0000000000000000000011"
APP_REF = "AA0000000000000000000006"
SRC_PHASE = "AA0000000000000000000007"
FRAME_PHASE = "AA0000000000000000000008"
RES_PHASE = "AA0000000000000000000009"
EMBED_PHASE = "AA0000000000000000000018"

lines = []
a = lines.append

a("// !$*UTF8*$!")
a("{")
a("\tarchiveVersion = 1;")
a("\tclasses = {")
a("\t};")
a("\tobjectVersion = 56;")
a("\tobjects = {")

a("\n/* Begin PBXBuildFile section */")
for (_, build) in ids.values():
    a(f"\t\t{build} /* in Sources */ = {{isa = PBXBuildFile; fileRef = {build.replace('AC', 'AB', 1)}; }};")
a(f"\t\t{ASSET_BUILD} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {ASSET_REF} /* Assets.xcassets */; }};")
a("/* End PBXBuildFile section */")

a("\n/* Begin PBXFileReference section */")
for (g, r), (ref, _) in ids.items():
    name = Path(r).name
    a(f'\t\t{ref} /* {name} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "{r}"; sourceTree = "<group>"; }};')
a(f'\t\t{ASSET_REF} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = "<group>"; }};')
a('\t\tAA0000000000000000000013 /* Info.plist */ = {isa = PBXFileReference; lastKnownFileType = text.plist.xml; path = Info.plist; sourceTree = "<group>"; };')
a(f'\t\t{APP_REF} /* dsh-duo.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = dsh-duo.app; sourceTree = BUILT_PRODUCTS_DIR; }};')
a("/* End PBXFileReference section */")

a("\n/* Begin PBXFrameworksBuildPhase section */")
a(f"\t\t{FRAME_PHASE} /* Frameworks */ = {{")
a("\t\t\tisa = PBXFrameworksBuildPhase;")
a("\t\t\tbuildActionMask = 2147483647;")
a("\t\t\tfiles = (")
a("\t\t\t);")
a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
a("\t\t};")
a("/* End PBXFrameworksBuildPhase section */")

a("\n/* Begin PBXGroup section */")
a("\t\tAA0000000000000000000002 = {")
a("\t\t\tisa = PBXGroup;")
a("\t\t\tchildren = (")
for g in GROUPS:
    a(f"\t\t\t\tAA00000000000000000000{20 + list(GROUPS).index(g)} /* {g} */,")
a(f"\t\t\t\tAA0000000000000000000012 /* Resources */,")
a("\t\t\t\tAA0000000000000000000004 /* Products */,")
a("\t\t\t);")
a('\t\t\tsourceTree = "<group>";')
a("\t\t};")
for g in GROUPS:
    idx = list(GROUPS).index(g)
    gid = f"AA00000000000000000000{20 + idx}"
    a(f"\t\t{gid} /* {g} */ = {{")
    a("\t\t\tisa = PBXGroup;")
    a("\t\t\tchildren = (")
    for (group, r), (ref, _) in ids.items():
        if group == g:
            a(f'\t\t\t\t{ref} /* {Path(r).name} */,')
    a("\t\t\t);")
    a(f"\t\t\tname = {g};")
    a(f"\t\t\tpath = Sources/{g};")
    a('\t\t\tsourceTree = "<group>";')
    a("\t\t};")
a("\t\tAA0000000000000000000012 /* Resources */ = {")
a("\t\t\tisa = PBXGroup;")
a("\t\t\tchildren = (")
a(f"\t\t\t\t{ASSET_REF} /* Assets.xcassets */,")
a("\t\t\t\tAA0000000000000000000013 /* Info.plist */,")
a("\t\t\t);")
a("\t\t\tname = Resources;")
a("\t\t\tpath = Resources;")
a('\t\t\tsourceTree = "<group>";')
a("\t\t};")
a("\t\tAA0000000000000000000004 /* Products */ = {")
a("\t\t\tisa = PBXGroup;")
a("\t\t\tchildren = (")
a(f"\t\t\t\t{APP_REF} /* dsh-duo.app */,")
a("\t\t\t);")
a("\t\t\tname = Products;")
a('\t\t\tsourceTree = "<group>";')
a("\t\t};")
a("/* End PBXGroup section */")

a("\n/* Begin PBXNativeTarget section */")
a("\t\tAA0000000000000000000005 /* dsh-duo */ = {")
a("\t\t\tisa = PBXNativeTarget;")
a("\t\t\tbuildConfigurationList = AA000000000000000000000B;")
a("\t\t\tbuildPhases = (")
a(f"\t\t\t\t{SRC_PHASE} /* Sources */,")
a(f"\t\t\t\t{FRAME_PHASE} /* Frameworks */,")
a(f"\t\t\t\t{RES_PHASE} /* Resources */,")
a(f"\t\t\t\t{EMBED_PHASE} /* Embed DSH Engine */,")
a("\t\t\t);")
a("\t\t\tbuildRules = (")
a("\t\t\t);")
a("\t\t\tdependencies = (")
a("\t\t\t);")
a("\t\t\tname = dsh-duo;")
a("\t\t\tproductName = dsh-duo;")
a(f"\t\t\tproductReference = {APP_REF} /* dsh-duo.app */;")
a('\t\t\tproductType = "com.apple.product-type.application";')
a("\t\t};")
a("/* End PBXNativeTarget section */")

a("\n/* Begin PBXProject section */")
a("\t\tAA0000000000000000000001 /* Project object */ = {")
a("\t\t\tisa = PBXProject;")
a("\t\t\tattributes = {")
a("\t\t\t\tBuildIndependentTargetsInParallel = 1;")
a("\t\t\t\tLastSwiftUpdateCheck = 2702;")
a("\t\t\t\tLastUpgradeCheck = 2702;")
a("\t\t\t\tTargetAttributes = {")
a("\t\t\t\t\tAA0000000000000000000005 = {")
a("\t\t\t\t\t\tCreatedOnToolsVersion = 27.2;")
a("\t\t\t\t\t};")
a("\t\t\t\t};")
a("\t\t\t};")
a("\t\t\tbuildConfigurationList = AA000000000000000000000A;")
a('\t\t\tcompatibilityVersion = "Xcode 14.0";')
a("\t\t\tdevelopmentRegion = zh_CN;")
a("\t\t\thasScannedForEncodings = 0;")
a("\t\t\tknownRegions = (")
a("\t\t\t\tzh_CN,")
a("\t\t\t\ten,")
a("\t\t\t\tBase,")
a("\t\t\t);")
a("\t\t\tmainGroup = AA0000000000000000000002;")
a("\t\t\tproductRefGroup = AA0000000000000000000004 /* Products */;")
a('\t\t\tprojectDirPath = "";')
a('\t\t\tprojectRoot = "";')
a("\t\t\ttargets = (")
a("\t\t\t\tAA0000000000000000000005 /* dsh-duo */,")
a("\t\t\t);")
a("\t\t};")
a("/* End PBXProject section */")

a("\n/* Begin PBXResourcesBuildPhase section */")
a(f"\t\t{RES_PHASE} /* Resources */ = {{")
a("\t\t\tisa = PBXResourcesBuildPhase;")
a("\t\t\tbuildActionMask = 2147483647;")
a("\t\t\tfiles = (")
a(f"\t\t\t\t{ASSET_BUILD} /* Assets.xcassets in Resources */,")
a("\t\t\t);")
a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
a("\t\t};")
a("/* End PBXResourcesBuildPhase section */")

a("\n/* Begin PBXSourcesBuildPhase section */")
a(f"\t\t{SRC_PHASE} /* Sources */ = {{")
a("\t\t\tisa = PBXSourcesBuildPhase;")
a("\t\t\tbuildActionMask = 2147483647;")
a("\t\t\tfiles = (")
for (_, build) in ids.values():
    a(f"\t\t\t\t{build} /* in Sources */,")
a("\t\t\t);")
a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
a("\t\t};")
a("/* End PBXSourcesBuildPhase section */")

a("\n/* Begin PBXShellScriptBuildPhase section */")
a(f"\t\t{EMBED_PHASE} /* Embed DSH Engine */ = {{")
a("\t\t\tisa = PBXShellScriptBuildPhase;")
a("\t\t\talwaysOutOfDate = 1;")
a("\t\t\tbuildActionMask = 2147483647;")
a("\t\t\tfiles = (")
a("\t\t\t);")
a("\t\t\tinputPaths = (")
a("\t\t\t);")
a("\t\t\tname = \"Embed DSH Engine\";")
a("\t\t\toutputPaths = (")
a("\t\t\t);")
a("\t\t\trunOnlyForDeploymentPostprocessing = 0;")
a("\t\t\tshellPath = /bin/sh;")
a("\t\t\tshellScript = \"/bin/sh \\\"$SRCROOT/Scripts/embed-engine.sh\\\"\";")
a("\t\t};")
a("/* End PBXShellScriptBuildPhase section */")

a("\n/* Begin XCBuildConfiguration section */")
for cfg, opt in [("AA000000000000000000000C", "Debug"), ("AA000000000000000000000D", "Release")]:
    a(f"\t\t{cfg} /* {opt} */ = {{")
    a("\t\t\tisa = XCBuildConfiguration;")
    a("\t\t\tbuildSettings = {")
    a("\t\t\t\tALWAYS_SEARCH_USER_PATHS = NO;")
    a("\t\t\t\tCLANG_ENABLE_OBJC_ARC = YES;")
    a(f"\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {DEPLOY};")
    a("\t\t\t\tSDKROOT = iphoneos;")
    a("\t\t\t};")
    a(f"\t\t\tname = {opt};")
    a("\t\t};")

for cfg, opt in [("AA000000000000000000000E", "Debug"), ("AA000000000000000000000F", "Release")]:
    a(f"\t\t{cfg} /* {opt} */ = {{")
    a("\t\t\tisa = XCBuildConfiguration;")
    a("\t\t\tbuildSettings = {")
    a("\t\t\t\tASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;")
    a("\t\t\t\tCLANG_ENABLE_MODULES = YES;")
    a("\t\t\t\tCODE_SIGN_STYLE = Automatic;")
    a(f"\t\t\t\tCURRENT_PROJECT_VERSION = 1;")
    a(f"\t\t\t\tDEVELOPMENT_TEAM = {TEAM};")
    a("\t\t\t\tENABLE_PREVIEWS = YES;")
    a("\t\t\t\tGENERATE_INFOPLIST_FILE = NO;")
    a("\t\t\t\tINFOPLIST_FILE = Resources/Info.plist;")
    a(f"\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = {DEPLOY};")
    a("\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (")
    a('\t\t\t\t\t"$(inherited)",')
    a('\t\t\t\t\t"@executable_path/Frameworks",')
    a("\t\t\t\t);")
    a("\t\t\t\tMARKETING_VERSION = 0.1.0;")
    a(f"\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = {BUNDLE};")
    a('\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";')
    a("\t\t\t\tSDKROOT = iphoneos;")
    a('\t\t\t\tSUPPORTED_PLATFORMS = "iphoneos iphonesimulator";')
    a("\t\t\t\tSWIFT_EMIT_LOC_STRINGS = YES;")
    a("\t\t\t\tSWIFT_VERSION = 5.0;")
    a("\t\t\t\tTARGETED_DEVICE_FAMILY = 1;")
    a("\t\t\t};")
    a(f"\t\t\tname = {opt};")
    a("\t\t};")
a("/* End XCBuildConfiguration section */")

a("\n/* Begin XCConfigurationList section */")
a("\t\tAA000000000000000000000A /* Build configuration list for PBXProject */ = {")
a("\t\t\tisa = XCConfigurationList;")
a("\t\t\tbuildConfigurations = (")
a("\t\t\t\tAA000000000000000000000C /* Debug */,")
a("\t\t\t\tAA000000000000000000000D /* Release */,")
a("\t\t\t);")
a("\t\t\tdefaultConfigurationIsVisible = 0;")
a("\t\t\tdefaultConfigurationName = Release;")
a("\t\t};")
a("\t\tAA000000000000000000000B /* Build configuration list for PBXNativeTarget */ = {")
a("\t\t\tisa = XCConfigurationList;")
a("\t\t\tbuildConfigurations = (")
a("\t\t\t\tAA000000000000000000000E /* Debug */,")
a("\t\t\t\tAA000000000000000000000F /* Release */,")
a("\t\t\t);")
a("\t\t\tdefaultConfigurationIsVisible = 0;")
a("\t\t\tdefaultConfigurationName = Release;")
a("\t\t};")
a("/* End XCConfigurationList section */")

a("\t};")
a("\trootObject = AA0000000000000000000001 /* Project object */;")
a("}")

PROJ.write_text("\n".join(lines) + "\n", encoding="utf-8")
print(f"generated {PROJ.relative_to(ROOT)} with {len(SWIFT_FILES)} swift files")
