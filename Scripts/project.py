"""Regenerate the checked-in project with python3. No package manager required."""
import hashlib
import json
from pathlib import Path
import plistlib
import os

os.chdir(Path(__file__).resolve().parents[1])
project = Path("Tilt.xcodeproj")
schemes = project / "xcshareddata/xcschemes"
schemes.mkdir(parents=True, exist_ok=True)
objects = {}

def ident(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()

def add(key, isa, **attrs):
    objects[ident(key)] = dict(isa=isa, **attrs)
    return ident(key)

def configs(name, settings):
    items = []
    for mode in ("Debug","Release"):
        flags = dict(settings)
        flags["SWIFT_OPTIMIZATION_LEVEL"] = "-Onone" if mode == "Debug" else "-O"
        flags["SWIFT_ACTIVE_COMPILATION_CONDITIONS"] = "DEBUG" if mode == "Debug" else ""
        items.append(add(name+mode, "XCBuildConfiguration", name=mode, buildSettings=flags))
    return add(name+"configs","XCConfigurationList",buildConfigurations=items,
               defaultConfigurationIsVisible=0, defaultConfigurationName="Release")

groups, targets, products = [], [], []
refs = {}
for folder in ["Shared","Mac","Duo","Config"]:
    files = []
    for p in sorted(Path(folder).glob("*.swift")) if folder != "Config" else [Path("Config/Mac.plist"), Path("Config/Duo.plist")]:
        refs[str(p)] = add(str(p),"PBXFileReference",path=p.name,sourceTree="<group>",
                          lastKnownFileType="sourcecode.swift" if p.suffix==".swift" else "text.plist.xml")
        files.append(refs[str(p)])
    if folder == "Config":
        icon = add("Tilt.icon","PBXFileReference",path="Tilt.icon",sourceTree="<group>",
                   lastKnownFileType="folder.iconcomposer.icon")
        files.append(icon)
    groups.append(add(folder,"PBXGroup",children=files,path=folder,sourceTree="<group>"))

languages = ["en", "fr", "de", "ja", "it"]
translations = []
for table in ("Localizable.strings", "InfoPlist.strings"):
    variants = [add(language + table, "PBXFileReference", name=language,
                    path=language + ".lproj/" + table, sourceTree="<group>", lastKnownFileType="text.plist.strings")
                for language in languages]
    translations.append(add(table, "PBXVariantGroup", children=variants, name=table, sourceTree="<group>"))
privacy = add("DuoPrivacy", "PBXFileReference", path="PrivacyInfo.xcprivacy", sourceTree="<group>",
              lastKnownFileType="text.xml")
groups.append(add("Resources", "PBXGroup", children=translations + [privacy], path="Resources", sourceTree="<group>"))

for platform, title in [("Mac","Tilt Mac"),("Duo","Tilt")]:
    mac = platform=="Mac"
    info = dict(CFBundleName="$(PRODUCT_NAME)",CFBundleDisplayName=title,
        CFBundleExecutable="$(EXECUTABLE_NAME)",CFBundleIdentifier="$(PRODUCT_BUNDLE_IDENTIFIER)",
        CFBundlePackageType="APPL", CFBundleShortVersionString="1.0",CFBundleVersion="16" if mac else "17",
        CFBundleDevelopmentRegion="en",CFBundleInfoDictionaryVersion="6.0",
        NSLocalNetworkUsageDescription="Tilt connects to paired devices on your local network.",
        NSBonjourServices=["_nanthaitilt._tcp"])
    settings = dict(SWIFT_VERSION="5.0",PRODUCT_NAME=title,PRODUCT_BUNDLE_IDENTIFIER="tech.nanthai.tilt."+platform.lower(),
        INFOPLIST_FILE="Config/"+platform+".plist",GENERATE_INFOPLIST_FILE="NO",CODE_SIGN_STYLE="Automatic",
        SDKROOT="macosx" if mac else "iphoneos",CURRENT_PROJECT_VERSION=info["CFBundleVersion"],MARKETING_VERSION="1.0",
        ASSETCATALOG_COMPILER_APPICON_NAME="Tilt",ENABLE_USER_SCRIPT_SANDBOXING="YES")
    if mac:
        settings["CODE_SIGN_ENTITLEMENTS"] = "Config/Mac.entitlements"
        Path(settings["CODE_SIGN_ENTITLEMENTS"]).write_bytes(plistlib.dumps({
            "keychain-access-groups": ["$(AppIdentifierPrefix)$(PRODUCT_BUNDLE_IDENTIFIER)"]
        }))
        settings.update(MACOSX_DEPLOYMENT_TARGET="15.0",ENABLE_HARDENED_RUNTIME="YES",ENABLE_APP_SANDBOX="NO")
        info.update(LSApplicationCategoryType="public.app-category.utilities",LSUIElement=True,LSMinimumSystemVersion="15.0",NSHighResolutionCapable=True,
            NSAudioCaptureUsageDescription="Send Mac audio to a paired device when both devices allow listening.",
            NSScreenCaptureUsageDescription="Share the selected display or window with a paired device.")
    else:
        settings.update(IPHONEOS_DEPLOYMENT_TARGET="27.1",TARGETED_DEVICE_FAMILY="1",
            SUPPORTED_PLATFORMS="iphoneos iphonesimulator",SUPPORTS_MACCATALYST="NO")
        # Scribe's optional return link only brings Tilt to the foreground.
        info.update(ITSAppUsesNonExemptEncryption=False,
                    CFBundleURLTypes=[dict(CFBundleURLName="tech.nanthai.tilt.duo", CFBundleURLSchemes=["nanthaitilt"])],
                    UILaunchScreen={},UIApplicationSceneManifest=dict(UIApplicationSupportsMultipleScenes=False),
                    NSFaceIDUsageDescription="Confirm your identity before connecting to a paired Mac.",
                    NSCameraUsageDescription="Scan the one-time pairing code shown by Tilt on your Mac.",
                    UISupportedInterfaceOrientations=["UIInterfaceOrientation"+x for x in ("Portrait","PortraitUpsideDown","LandscapeLeft","LandscapeRight")])
    Path(settings["INFOPLIST_FILE"]).write_bytes(plistlib.dumps(info))
    source_files=[add(title+p,"PBXBuildFile",fileRef=ref) for p,ref in refs.items() if p.startswith(("Shared/",platform+"/"))
                  or (mac and p in {"Duo/Client.swift","Duo/Sound.swift"})]
    resources = [add(title+"icon","PBXBuildFile",fileRef=icon)]
    if not mac:
        resources.append(add("DuoPrivacyResource", "PBXBuildFile", fileRef=privacy))
    resources.extend(add(title + table, "PBXBuildFile", fileRef=table) for table in translations)
    phases = [add(title+kind,"PBX"+kind+"BuildPhase",buildActionMask=2147483647,
              files=source_files if kind=="Sources" else resources if kind=="Resources" else [],runOnlyForDeploymentPostprocessing=0)
              for kind in ("Sources","Frameworks","Resources")]
    product=add(title+"app","PBXFileReference",explicitFileType="wrapper.application",
                path=title+".app",sourceTree="BUILT_PRODUCTS_DIR",includeInIndex=0)
    products.append(product)
    target=add(title+"target","PBXNativeTarget",name=title,productName=title,productReference=product,
          buildConfigurationList=configs(title,settings),buildPhases=phases,buildRules=[],dependencies=[],
          productType="com.apple.product-type.application")
    targets.append(target)
    ref=f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{target}" BuildableName="{title}.app" BlueprintName="{title}" ReferencedContainer="container:Tilt.xcodeproj"/>'
    (schemes/(title+".xcscheme")).write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2700" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES">
    <BuildActionEntries><BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{ref}</BuildActionEntry></BuildActionEntries>
  </BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB"><Testables/></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES"><BuildableProductRunnable runnableDebuggingMode="0">{ref}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')

pg=add("products","PBXGroup",children=products,name="Products",sourceTree="<group>")
root=add("root","PBXGroup",children=groups+[pg],sourceTree="<group>")
obj=add("project","PBXProject",attributes=dict(BuildIndependentTargetsInParallel="YES"),
        buildConfigurationList=configs("project",dict(CLANG_ENABLE_MODULES="YES",SWIFT_STRICT_CONCURRENCY="minimal")),
        compatibilityVersion="Xcode 14.0",developmentRegion="en",hasScannedForEncodings=0,knownRegions=languages+["Base"],
        mainGroup=root,productRefGroup=pg,projectDirPath="",projectRoot="",targets=targets)

def dump(val,indent=""):
    pad=indent+"\t"
    if isinstance(val,dict):
        return "{\n"+"".join(pad+k+" = "+dump(v,pad)+";\n" for k,v in val.items())+indent+"}"
    if isinstance(val,list):
        return "(\n"+"".join(pad+dump(v,pad)+",\n" for v in val)+indent+")"
    return json.dumps(val)
(project/"project.pbxproj").write_text("// !$*UTF8*$!\n"+dump(dict(archiveVersion=1,classes={},objectVersion=56,objects=objects,rootObject=obj))+"\n")
