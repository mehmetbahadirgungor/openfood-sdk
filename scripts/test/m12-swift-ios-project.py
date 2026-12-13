#!/usr/bin/env python3
"""Generate a deterministic minimal Xcode project and shared scheme for SwiftPM iOS simulator consumers."""

from __future__ import annotations

import argparse
from pathlib import Path
from xml.etree import ElementTree as ET


PROJECT_NAME = "OpenFoodSimulatorConsumer"
SCHEME_NAME = "OpenFoodSimulatorFixture"

TARGET_ID = "0F0000010000000000000010"
PRODUCT_REF_ID = "0F0000010000000000000011"
SOURCE_FILE_ID = "0F0000010000000000000012"
SOURCE_BUILD_FILE_ID = "0F0000010000000000000013"
SOURCES_PHASE_ID = "0F0000010000000000000014"
FRAMEWORKS_PHASE_ID = "0F0000010000000000000015"

PROJECT_ID = "0F0000010000000000000001"
MAIN_GROUP_ID = "0F0000010000000000000002"
SOURCES_GROUP_ID = "0F0000010000000000000003"
PRODUCTS_GROUP_ID = "0F0000010000000000000004"

PROJ_CONFIG_LIST_ID = "0F0000010000000000000020"
PROJ_DEBUG_ID = "0F0000010000000000000021"
PROJ_RELEASE_ID = "0F0000010000000000000022"
TGT_CONFIG_LIST_ID = "0F0000010000000000000030"
TGT_DEBUG_ID = "0F0000010000000000000031"
TGT_RELEASE_ID = "0F0000010000000000000032"

PACKAGES = {
    "core": (
        ("../openfood", "OpenFood", "0F0000010000000000000101", "0F0000010000000000000201", "0F0000010000000000000301"),
    ),
    "off": (
        ("../openfood", "OpenFood", "0F0000010000000000000101", "0F0000010000000000000201", "0F0000010000000000000301"),
        ("../openfood-off", "OpenFoodOff", "0F0000010000000000000102", "0F0000010000000000000202", "0F0000010000000000000302"),
    ),
    "usda": (
        ("../openfood", "OpenFood", "0F0000010000000000000101", "0F0000010000000000000201", "0F0000010000000000000301"),
        ("../openfood-usda", "OpenFoodUsda", "0F0000010000000000000103", "0F0000010000000000000203", "0F0000010000000000000303"),
    ),
    "both": (
        ("../openfood", "OpenFood", "0F0000010000000000000101", "0F0000010000000000000201", "0F0000010000000000000301"),
        ("../openfood-off", "OpenFoodOff", "0F0000010000000000000102", "0F0000010000000000000202", "0F0000010000000000000302"),
        ("../openfood-usda", "OpenFoodUsda", "0F0000010000000000000103", "0F0000010000000000000203", "0F0000010000000000000303"),
    ),
}


def render_pbxproj(mode: str) -> str:
    entries = PACKAGES[mode]
    product_build_files = "\n".join(
        f'\t\t{bf_id} /* {prod} in Frameworks */ = {{isa = PBXBuildFile; productRef = {dep_id} /* {prod} */; }};'
        for _, prod, _, dep_id, bf_id in entries
    )
    framework_files = "\n".join(
        f'\t\t\t\t{bf_id} /* {prod} in Frameworks */,'
        for _, prod, _, _, bf_id in entries
    )
    target_product_deps = "\n".join(
        f'\t\t\t\t{dep_id} /* {prod} */,'
        for _, prod, _, dep_id, _ in entries
    )
    project_pkg_refs = "\n".join(
        f'\t\t\t\t{pkg_id} /* XCLocalSwiftPackageReference "{rel}" */,'
        for rel, _, pkg_id, _, _ in entries
    )
    local_pkg_section = "\n".join(
        f'\t\t{pkg_id} /* XCLocalSwiftPackageReference "{rel}" */ = {{\n'
        f'\t\t\tisa = XCLocalSwiftPackageReference;\n'
        f'\t\t\trelativePath = "{rel}";\n'
        f'\t\t}};'
        for rel, _, pkg_id, _, _ in entries
    )
    product_dep_section = "\n".join(
        f'\t\t{dep_id} /* {prod} */ = {{\n'
        f'\t\t\tisa = XCSwiftPackageProductDependency;\n'
        f'\t\t\tpackage = {pkg_id} /* XCLocalSwiftPackageReference "{rel}" */;\n'
        f'\t\t\tproductName = {prod};\n'
        f'\t\t}};'
        for rel, prod, pkg_id, dep_id, _ in entries
    )

    return f"""// !$*UTF8*$!
{{
\tarchiveVersion = 1;
\tclasses = {{
\t}};
\tobjectVersion = 56;
\tobjects = {{

/* Begin PBXBuildFile section */
\t\t{SOURCE_BUILD_FILE_ID} /* Fixture.swift in Sources */ = {{isa = PBXBuildFile; fileRef = {SOURCE_FILE_ID} /* Fixture.swift */; }};
{product_build_files}
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
\t\t{PRODUCT_REF_ID} /* {SCHEME_NAME} */ = {{isa = PBXFileReference; explicitFileType = "compiled.mach-o.executable"; includeInIndex = 0; path = {SCHEME_NAME}; sourceTree = BUILT_PRODUCTS_DIR; }};
\t\t{SOURCE_FILE_ID} /* Fixture.swift */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "Sources/{SCHEME_NAME}/Fixture.swift"; sourceTree = "<group>"; }};
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
\t\t{FRAMEWORKS_PHASE_ID} /* Frameworks */ = {{
\t\t\tisa = PBXFrameworksBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
{framework_files}
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
\t\t{MAIN_GROUP_ID} = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{SOURCES_GROUP_ID} /* Sources */,
\t\t\t\t{PRODUCTS_GROUP_ID} /* Products */,
\t\t\t);
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{SOURCES_GROUP_ID} /* Sources */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{SOURCE_FILE_ID} /* Fixture.swift */,
\t\t\t);
\t\t\tname = Sources;
\t\t\tsourceTree = "<group>";
\t\t}};
\t\t{PRODUCTS_GROUP_ID} /* Products */ = {{
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t{PRODUCT_REF_ID} /* {SCHEME_NAME} */,
\t\t\t);
\t\t\tname = Products;
\t\t\tsourceTree = "<group>";
\t\t}};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
\t\t{TARGET_ID} /* {SCHEME_NAME} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {TGT_CONFIG_LIST_ID} /* Build configuration list for PBXNativeTarget "{SCHEME_NAME}" */;
\t\t\tbuildPhases = (
\t\t\t\t{SOURCES_PHASE_ID} /* Sources */,
\t\t\t\t{FRAMEWORKS_PHASE_ID} /* Frameworks */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = {SCHEME_NAME};
\t\t\tpackageProductDependencies = (
{target_product_deps}
\t\t\t);
\t\t\tproductName = {SCHEME_NAME};
\t\t\tproductReference = {PRODUCT_REF_ID} /* {SCHEME_NAME} */;
\t\t\tproductType = "com.apple.product-type.tool";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{PROJECT_ID} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1640;
\t\t\t\tLastUpgradeCheck = 1640;
\t\t\t}};
\t\t\tbuildConfigurationList = {PROJ_CONFIG_LIST_ID} /* Build configuration list for PBXProject "{PROJECT_NAME}" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = en;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t);
\t\t\tmainGroup = {MAIN_GROUP_ID};
\t\t\tpackageReferences = (
{project_pkg_refs}
\t\t\t);
\t\t\tproductRefGroup = {PRODUCTS_GROUP_ID} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{TARGET_ID} /* {SCHEME_NAME} */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXSourcesBuildPhase section */
\t\t{SOURCES_PHASE_ID} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t\t{SOURCE_BUILD_FILE_ID} /* Fixture.swift in Sources */,
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
\t\t{PROJ_DEBUG_ID} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGNING_ALLOWED = NO;
\t\t\t\tCODE_SIGN_IDENTITY = "";
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 16.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSUPPORTED_PLATFORMS = "iphonesimulator iphoneos";
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-Onone";
\t\t\t\tSWIFT_TREAT_WARNINGS_AS_ERRORS = YES;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{PROJ_RELEASE_ID} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tCODE_SIGNING_ALLOWED = NO;
\t\t\t\tCODE_SIGN_IDENTITY = "";
\t\t\t\tIPHONEOS_DEPLOYMENT_TARGET = 16.0;
\t\t\t\tSDKROOT = iphoneos;
\t\t\t\tSUPPORTED_PLATFORMS = "iphonesimulator iphoneos";
\t\t\t\tSWIFT_COMPILATION_MODE = wholemodule;
\t\t\t\tSWIFT_OPTIMIZATION_LEVEL = "-O";
\t\t\t\tSWIFT_TREAT_WARNINGS_AS_ERRORS = YES;
\t\t\t\tSWIFT_VERSION = 6.0;
\t\t\t\tTARGETED_DEVICE_FAMILY = "1,2";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
\t\t{TGT_DEBUG_ID} /* Debug */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tOTHER_SWIFT_FLAGS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"-parse-as-library",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "org.openfood.sdk.simulator.fixture";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t}};
\t\t\tname = Debug;
\t\t}};
\t\t{TGT_RELEASE_ID} /* Release */ = {{
\t\t\tisa = XCBuildConfiguration;
\t\t\tbuildSettings = {{
\t\t\t\tLD_RUNPATH_SEARCH_PATHS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"@executable_path/Frameworks",
\t\t\t\t);
\t\t\t\tOTHER_SWIFT_FLAGS = (
\t\t\t\t\t"$(inherited)",
\t\t\t\t\t"-parse-as-library",
\t\t\t\t);
\t\t\t\tPRODUCT_BUNDLE_IDENTIFIER = "org.openfood.sdk.simulator.fixture";
\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";
\t\t\t}};
\t\t\tname = Release;
\t\t}};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
\t\t{PROJ_CONFIG_LIST_ID} /* Build configuration list for PBXProject "{PROJECT_NAME}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{PROJ_DEBUG_ID} /* Debug */,
\t\t\t\t{PROJ_RELEASE_ID} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
\t\t{TGT_CONFIG_LIST_ID} /* Build configuration list for PBXNativeTarget "{SCHEME_NAME}" */ = {{
\t\t\tisa = XCConfigurationList;
\t\t\tbuildConfigurations = (
\t\t\t\t{TGT_DEBUG_ID} /* Debug */,
\t\t\t\t{TGT_RELEASE_ID} /* Release */,
\t\t\t);
\t\t\tdefaultConfigurationIsVisible = 0;
\t\t\tdefaultConfigurationName = Release;
\t\t}};
/* End XCConfigurationList section */

/* Begin XCLocalSwiftPackageReference section */
{local_pkg_section}
/* End XCLocalSwiftPackageReference section */

/* Begin XCSwiftPackageProductDependency section */
{product_dep_section}
/* End XCSwiftPackageProductDependency section */
\t}};
\trootObject = {PROJECT_ID} /* Project object */;
}}
"""


def render_xcscheme() -> str:
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1640"
   version = "1.7">
   <BuildAction
      parallelizeBuildables = "YES"
      buildImplicitDependencies = "YES">
      <BuildActionEntries>
         <BuildActionEntry
            buildForTesting = "YES"
            buildForRunning = "YES"
            buildForProfiling = "YES"
            buildForArchiving = "YES"
            buildForAnalyzing = "YES">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "{TARGET_ID}"
               BuildableName = "{SCHEME_NAME}"
               BlueprintName = "{SCHEME_NAME}"
               ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
            </BuildableReference>
         </BuildActionEntry>
      </BuildActionEntries>
   </BuildAction>
   <TestAction
      buildConfiguration = "Debug"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      shouldUseLaunchSchemeArgsEnv = "YES">
      <Testables>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Release"
      selectedDebuggerIdentifier = "Xcode.DebuggerFoundation.Debugger.LLDB"
      selectedLauncherIdentifier = "Xcode.DebuggerFoundation.Launcher.LLDB"
      launchStyle = "0"
      useCustomWorkingDirectory = "NO"
      ignoresPersistentStateOnLaunch = "NO"
      debugDocumentVersioning = "YES"
      debugServiceExtension = "internal"
      allowLocationSimulation = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{TARGET_ID}"
            BuildableName = "{SCHEME_NAME}"
            BlueprintName = "{SCHEME_NAME}"
            ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ProfileAction
      buildConfiguration = "Release"
      shouldUseLaunchSchemeArgsEnv = "YES"
      savedToolIdentifier = ""
      useCustomWorkingDirectory = "NO"
      debugDocumentVersioning = "YES">
      <BuildableProductRunnable
         runnableDebuggingMode = "0">
         <BuildableReference
            BuildableIdentifier = "primary"
            BlueprintIdentifier = "{TARGET_ID}"
            BuildableName = "{SCHEME_NAME}"
            BlueprintName = "{SCHEME_NAME}"
            ReferencedContainer = "container:{PROJECT_NAME}.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </ProfileAction>
   <AnalyzeAction
      buildConfiguration = "Debug">
   </AnalyzeAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
"""


def generate(consumer_dir: Path, mode: str) -> Path:
    xcodeproj = consumer_dir / f"{PROJECT_NAME}.xcodeproj"
    schemes_dir = xcodeproj / "xcshareddata" / "xcschemes"
    schemes_dir.mkdir(parents=True, exist_ok=True)
    pbxproj = render_pbxproj(mode)
    (xcodeproj / "project.pbxproj").write_text(pbxproj, encoding="utf-8", newline="\n")
    scheme_xml = render_xcscheme()
    ET.fromstring(scheme_xml)
    (schemes_dir / f"{SCHEME_NAME}.xcscheme").write_text(scheme_xml, encoding="utf-8", newline="\n")
    return xcodeproj


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("consumer_dir", type=Path)
    parser.add_argument("mode", choices=("core", "off", "usda", "both"))
    args = parser.parse_args()
    xcodeproj = generate(args.consumer_dir, args.mode)
    print(xcodeproj)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
