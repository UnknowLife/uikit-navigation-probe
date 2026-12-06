"""Generate a small Xcode app/UI-test project using just the standard library."""
import json
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

src, project = map(lambda value: Path(value).resolve(), sys.argv[1:3])
variant = sys.argv[3]
assert variant in ("composer", "catalog")
bundle = "org.example.iconcomparison." + variant
project.mkdir(parents=True, exist_ok=True)
objects = {}

def ref(n):
    return f"{n:024X}"

def add(n, isa, **attrs):
    objects[ref(n)] = dict(isa=isa, **attrs)

def refs(*nums):
    return [ref(n) for n in nums]

def encode(value):
    if isinstance(value, dict):
        return "{" + "".join(f"{json.dumps(k)}={encode(v)};" for k,v in value.items()) + "}"
    if isinstance(value, list):
        return "(" + "".join(encode(v)+"," for v in value) + ")"
    return json.dumps(str(value), ensure_ascii=True)

parent = "IconComparison"
test = "IconComparisonUITests"
add(1, "PBXProject", buildConfigurationList=ref(20), compatibilityVersion="Xcode 14.0",
    developmentRegion="en", knownRegions=["en", "Base"], mainGroup=ref(4), productRefGroup=ref(5),
    projectDirPath="", projectRoot="", targets=refs(2, 3),
    attributes={"TargetAttributes":{ref(3):{"TestTargetID":ref(2)}}})
add(2, "PBXNativeTarget", buildConfigurationList=ref(21), buildPhases=refs(10, 40), buildRules=[],
    dependencies=[], name=parent, productName=parent, productReference=ref(8),
    productType="com.apple.product-type.application")
add(3, "PBXNativeTarget", buildConfigurationList=ref(22), buildPhases=refs(11), buildRules=[],
    dependencies=refs(15), name=test, productName=test, productReference=ref(9),
    productType="com.apple.product-type.bundle.ui-testing")
resources = (("ProbePrimary.icon", "folder.iconcomposer.icon"), ("ProbeAlternate.icon", "folder.iconcomposer.icon")) if variant == "composer" else (("Assets.xcassets", "folder.assetcatalog"),)
resource_ids = list(range(41, 41 + len(resources)))
for n, (name, kind) in zip(resource_ids, resources):
    add(n, "PBXFileReference", lastKnownFileType=kind, name=name,
        path=str(project.parent / "assets" / name), sourceTree="<absolute>")
    add(n+10, "PBXBuildFile", fileRef=ref(n))
add(40, "PBXResourcesBuildPhase", buildActionMask=2147483647,
    files=refs(*(n+10 for n in resource_ids)), runOnlyForDeploymentPostprocessing=0)
add(4, "PBXGroup", children=refs(6,7,5, *resource_ids), sourceTree="<group>")
add(5, "PBXGroup", children=refs(8,9), name="Products", sourceTree="<group>")
for n,name in [(6,"IconComparison.swift"),(7,"IconComparisonUITests.swift")]:
    add(n,"PBXFileReference",lastKnownFileType="sourcecode.swift",name=name,
        path=str(src/name),sourceTree="<absolute>")
for n,name,kind in [(8,"IconComparison.app","wrapper.application"),(9,test+".xctest","wrapper.cfbundle")]:
    add(n,"PBXFileReference",explicitFileType=kind,path=name,sourceTree="BUILT_PRODUCTS_DIR")
for phase,file,source in [(10,12,6),(11,13,7)]:
    add(phase,"PBXSourcesBuildPhase",buildActionMask=2147483647,files=refs(file),runOnlyForDeploymentPostprocessing=0)
    add(file,"PBXBuildFile",fileRef=ref(source))
add(14,"PBXContainerItemProxy",containerPortal=ref(1),proxyType=1,
    remoteGlobalIDString=ref(2),remoteInfo=parent)
add(15,"PBXTargetDependency",target=ref(2),targetProxy=ref(14))
for c in [20,21,22]:
    add(c,"XCConfigurationList",buildConfigurations=refs(c+10),defaultConfigurationIsVisible=0,defaultConfigurationName="Debug")
build = {"SDKROOT":"iphoneos","SUPPORTED_PLATFORMS":"iphoneos iphonesimulator",
         "IPHONEOS_DEPLOYMENT_TARGET":"27.0","SWIFT_VERSION":"5.0","TARGETED_DEVICE_FAMILY":"1"}
add(30,"XCBuildConfiguration",buildSettings=build,name="Debug")
add(31,"XCBuildConfiguration",buildSettings={"GENERATE_INFOPLIST_FILE":"YES", "PRODUCT_BUNDLE_IDENTIFIER":bundle,
    "PRODUCT_NAME":"IconComparison", "CURRENT_PROJECT_VERSION":"1", "MARKETING_VERSION":"1.0", "INFOPLIST_KEY_CFBundleDisplayName":variant.capitalize() + " Icons",
    "INFOPLIST_KEY_UILaunchScreen_Generation":"YES", "INFOPLIST_KEY_UIApplicationSceneManifest_Generation":"YES",
    "ASSETCATALOG_COMPILER_APPICON_NAME":"ProbePrimary",
    "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES":"ProbeAlternate",
    "ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS":"NO"},name="Debug")
add(32,"XCBuildConfiguration",buildSettings={"GENERATE_INFOPLIST_FILE":"YES",
    "PRODUCT_BUNDLE_IDENTIFIER":bundle + ".uitests","PRODUCT_NAME":test,
    "TEST_TARGET_NAME":parent},name="Debug")
project.joinpath("project.pbxproj").write_text(
    "// !$*UTF8*$!\n"+encode({"archiveVersion":1,"classes":{},"objectVersion":56,
                              "objects":objects,"rootObject":ref(1)})+"\n")

scheme=ET.Element("Scheme",LastUpgradeVersion="2710",version="1.7")
def build_ref(where,n,name,target):
    return ET.SubElement(where,"BuildableReference",BuildableIdentifier="primary",
                        BlueprintIdentifier=ref(n),BuildableName=name,
                        BlueprintName=target,ReferencedContainer="container:"+project.name)
run=ET.SubElement(scheme,"BuildAction",parallelizeBuildables="NO",buildImplicitDependencies="YES")
entries=ET.SubElement(run,"BuildActionEntries")
for n,name,target in [(2,"IconComparison.app",parent),(3,test+".xctest",test)]:
    e=ET.SubElement(entries,"BuildActionEntry",buildForTesting="YES",buildForRunning="YES",
                    buildForProfiling="NO",buildForArchiving="NO",buildForAnalyzing="NO")
    build_ref(e,n,name,target)
test_action=ET.SubElement(scheme,"TestAction",buildConfiguration="Debug",
    selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",
    selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB",
    shouldUseLaunchSchemeArgsEnv="NO")
testables=ET.SubElement(test_action,"Testables")
build_ref(ET.SubElement(testables,"TestableReference",skipped="NO",parallelizable="NO"),3,test+".xctest",test)
build_ref(ET.SubElement(test_action,"MacroExpansion"),2,"IconComparison.app",parent)
launch=ET.SubElement(scheme,"LaunchAction",buildConfiguration="Debug",
    selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB",
    selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB",launchStyle="0")
build_ref(ET.SubElement(launch,"BuildableProductRunnable",runnableDebuggingMode="0"),2,"IconComparison.app",parent)
d=project/"xcshareddata"/"xcschemes"
d.mkdir(parents=True,exist_ok=True)
ET.ElementTree(scheme).write(d/"IconComparison.xcscheme",encoding="utf-8",xml_declaration=True)
