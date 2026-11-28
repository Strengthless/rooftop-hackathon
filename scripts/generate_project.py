#!/usr/bin/env python3
"""Generate the dependency-free Xcode project; no XcodeGen installation needed."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
objects = []


def uid(n):
    return f"C0{n:022X}"


def add(n, body):
    objects.append(f"\t\t{uid(n)} = {{ {body} }};")


add(1, f'isa = PBXProject; attributes = {{ BuildIndependentTargetsInParallel = YES; LastUpgradeCheck = 1600; }}; buildConfigurationList = {uid(100)}; compatibilityVersion = "Xcode 16.0"; developmentRegion = en; knownRegions = (en, Base); mainGroup = {uid(2)}; productRefGroup = {uid(3)}; projectDirPath = ""; projectRoot = ""; targets = ({uid(10)}, {uid(20)});')
add(2, f'isa = PBXGroup; children = ({uid(4)}, {uid(5)}, {uid(6)}, {uid(3)}); sourceTree = "<group>";')
add(3, f'isa = PBXGroup; children = ({uid(11)}, {uid(21)}); name = Products; sourceTree = "<group>";')
add(4, 'isa = PBXFileSystemSynchronizedRootGroup; path = Shared; sourceTree = "<group>";')
add(5, f'isa = PBXFileSystemSynchronizedRootGroup; exceptions = ({uid(7)}); path = iOS; sourceTree = "<group>";')
add(6, f'isa = PBXFileSystemSynchronizedRootGroup; exceptions = ({uid(8)}); path = macOS; sourceTree = "<group>";')
add(7, f'isa = PBXFileSystemSynchronizedBuildFileExceptionSet; membershipExceptions = (Info.plist); target = {uid(10)};')
add(8, f'isa = PBXFileSystemSynchronizedBuildFileExceptionSet; membershipExceptions = (Info.plist); target = {uid(20)};')

for target, folder, product, platform in [(10, 5, "ControlPivot", "iphoneos"), (20, 6, "ControlPivotMac", "macosx")]:
    add(target, f'isa = PBXNativeTarget; buildConfigurationList = {uid(target + 100)}; buildPhases = ({uid(target + 2)}, {uid(target + 3)}, {uid(target + 4)}); buildRules = (); dependencies = (); fileSystemSynchronizedGroups = ({uid(4)}, {uid(folder)}); name = {product}; productName = {product}; productReference = {uid(target + 1)}; productType = "com.apple.product-type.application";')
    add(target + 1, f'isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {product}.app; sourceTree = BUILT_PRODUCTS_DIR;')
    for offset, phase in [(2, "Sources"), (3, "Frameworks"), (4, "Resources")]:
        add(target + offset, f'isa = PBX{phase}BuildPhase; buildActionMask = 2147483647; files = (); runOnlyForDeploymentPostprocessing = 0;')
    for offset, config in [(200, "Debug"), (201, "Release")]:
        common = f'CODE_SIGN_STYLE = Automatic; DEVELOPMENT_TEAM = 66VFXNYQT7; CURRENT_PROJECT_VERSION = 15; MARKETING_VERSION = 0.2.13; GENERATE_INFOPLIST_FILE = YES; INFOPLIST_FILE = {"iOS" if platform == "iphoneos" else "macOS"}/Info.plist; PRODUCT_NAME = "$(TARGET_NAME)"; PRODUCT_BUNDLE_IDENTIFIER = com.rooftop.controlpivot.{"mobile" if platform == "iphoneos" else "mac"}; SDKROOT = {platform}; SWIFT_VERSION = 5.0; ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; ENABLE_USER_SCRIPT_SANDBOXING = YES;'
        if platform == "iphoneos":
            common += ' IPHONEOS_DEPLOYMENT_TARGET = 18.0; SUPPORTED_PLATFORMS = "iphoneos iphonesimulator"; TARGETED_DEVICE_FAMILY = 1; SUPPORTS_MACCATALYST = NO; SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/Frameworks";'
        else:
            common += ' MACOSX_DEPLOYMENT_TARGET = 15.0; SUPPORTED_PLATFORMS = macosx; ENABLE_APP_SANDBOX = NO; ENABLE_HARDENED_RUNTIME = YES; LD_RUNPATH_SEARCH_PATHS = "$(inherited) @executable_path/../Frameworks";'
        add(target + offset, f'isa = XCBuildConfiguration; buildSettings = {{ {common} }}; name = {config};')
    add(target + 100, f'isa = XCConfigurationList; buildConfigurations = ({uid(target + 200)}, {uid(target + 201)}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')

for n, config, settings in [(300, "Debug", 'DEBUG_INFORMATION_FORMAT = dwarf; ENABLE_TESTABILITY = YES; SWIFT_OPTIMIZATION_LEVEL = "-Onone"; SWIFT_ACTIVE_COMPILATION_CONDITIONS = "DEBUG $(inherited)"; GCC_PREPROCESSOR_DEFINITIONS = ("DEBUG=1", "$(inherited)"); ONLY_ACTIVE_ARCH = YES;'), (301, "Release", 'DEBUG_INFORMATION_FORMAT = "dwarf-with-dsym"; SWIFT_COMPILATION_MODE = wholemodule; SWIFT_OPTIMIZATION_LEVEL = "-O"; VALIDATE_PRODUCT = YES;')]:
    add(n, f'isa = XCBuildConfiguration; buildSettings = {{ CLANG_ENABLE_MODULES = YES; CLANG_ENABLE_OBJC_ARC = YES; GCC_C_LANGUAGE_STANDARD = gnu17; CLANG_WARN_DOCUMENTATION_COMMENTS = YES; {settings} }}; name = {config};')
add(100, f'isa = XCConfigurationList; buildConfigurations = ({uid(300)}, {uid(301)}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')

project = ROOT / "ControlPivot.xcodeproj"
project.mkdir(exist_ok=True)
(project / "project.pbxproj").write_text('// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 71;\n\tobjects = {\n' + "\n".join(objects) + f'\n\t}};\n\trootObject = {uid(1)};\n}}\n')

schemes = project / "xcshareddata/xcschemes"
schemes.mkdir(parents=True, exist_ok=True)
for target, product, name in [(10, "ControlPivot", "Control Pivot iOS"), (20, "ControlPivotMac", "Control Pivot Mac")]:
    ref = f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid(target)}" BuildableName="{product}.app" BlueprintName="{product}" ReferencedContainer="container:ControlPivot.xcodeproj"/>'
    (schemes / f"{name}.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1600" version="1.3">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables/></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" debugServiceExtension="internal" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES" savedToolIdentifier="" useCustomWorkingDirectory="NO" debugDocumentVersioning="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
print("Generated ControlPivot.xcodeproj (iPhone + Mac)")
