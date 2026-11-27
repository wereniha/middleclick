import hashlib, sys
out = sys.argv[1]
def gid(name): return hashlib.md5(name.encode()).hexdigest()[:24].upper()
T = "TrackpadMiddleDrag"
sources = ["TrackpadMiddleDragApp.swift","AppController.swift","GestureEngine.swift","MouseEmulator.swift",
           "EventFilter.swift","SystemChecks.swift","MenuView.swift","HelpView.swift","DiagnosticLog.swift","MTBridge.c"]
others = ["MTBridge.h","TrackpadMiddleDrag-Bridging-Header.h","Info.plist"]
def ftype(f):
    return {"swift":"sourcecode.swift","c":"sourcecode.c.c","h":"sourcecode.c.h","plist":"text.plist.xml"}[f.rsplit(".",1)[1]]
P = gid("project"); MAIN=gid("maingroup"); GRP=gid("srcgroup"); PRODG=gid("productsgroup")
APP=gid("app"); TGT=gid("target"); SRC=gid("sourcesphase"); FW=gid("fwphase"); RES=gid("resphase")
PCL=gid("projconflist"); TCL=gid("tgtconflist")
PD=gid("projdebug"); PR=gid("projrelease"); TD=gid("tgtdebug"); TR=gid("tgtrelease")
L=[]
a=L.append
a("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 56;\n\tobjects = {\n")
a("\n/* Begin PBXBuildFile section */\n")
for f in sources:
    a(f"\t\t{gid('bf'+f)} /* {f} in Sources */ = {{isa = PBXBuildFile; fileRef = {gid('fr'+f)} /* {f} */; }};\n")
a("/* End PBXBuildFile section */\n\n/* Begin PBXFileReference section */\n")
a(f"\t\t{APP} /* {T}.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = {T}.app; sourceTree = BUILT_PRODUCTS_DIR; }};\n")
for f in sources+others:
    a(f"\t\t{gid('fr'+f)} /* {f} */ = {{isa = PBXFileReference; lastKnownFileType = {ftype(f)}; path = \"{f}\"; sourceTree = \"<group>\"; }};\n")
a("/* End PBXFileReference section */\n\n/* Begin PBXFrameworksBuildPhase section */\n")
a(f"\t\t{FW} /* Frameworks */ = {{\n\t\t\tisa = PBXFrameworksBuildPhase;\n\t\t\tbuildActionMask = 2147483647;\n\t\t\tfiles = (\n\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t}};\n")
a("/* End PBXFrameworksBuildPhase section */\n\n/* Begin PBXGroup section */\n")
a(f"\t\t{MAIN} = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t{GRP} /* {T} */,\n\t\t\t\t{PRODG} /* Products */,\n\t\t\t);\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
a(f"\t\t{PRODG} /* Products */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n\t\t\t\t{APP} /* {T}.app */,\n\t\t\t);\n\t\t\tname = Products;\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
a(f"\t\t{GRP} /* {T} */ = {{\n\t\t\tisa = PBXGroup;\n\t\t\tchildren = (\n")
for f in sources+others: a(f"\t\t\t\t{gid('fr'+f)} /* {f} */,\n")
a(f"\t\t\t);\n\t\t\tpath = {T};\n\t\t\tsourceTree = \"<group>\";\n\t\t}};\n")
a("/* End PBXGroup section */\n\n/* Begin PBXNativeTarget section */\n")
a(f"""\t\t{TGT} /* {T} */ = {{
\t\t\tisa = PBXNativeTarget;
\t\t\tbuildConfigurationList = {TCL} /* Build configuration list for PBXNativeTarget "{T}" */;
\t\t\tbuildPhases = (
\t\t\t\t{SRC} /* Sources */,
\t\t\t\t{FW} /* Frameworks */,
\t\t\t\t{RES} /* Resources */,
\t\t\t);
\t\t\tbuildRules = (
\t\t\t);
\t\t\tdependencies = (
\t\t\t);
\t\t\tname = {T};
\t\t\tproductName = {T};
\t\t\tproductReference = {APP} /* {T}.app */;
\t\t\tproductType = "com.apple.product-type.application";
\t\t}};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
\t\t{P} /* Project object */ = {{
\t\t\tisa = PBXProject;
\t\t\tattributes = {{
\t\t\t\tBuildIndependentTargetsInParallel = 1;
\t\t\t\tLastSwiftUpdateCheck = 1600;
\t\t\t\tLastUpgradeCheck = 1600;
\t\t\t\tTargetAttributes = {{
\t\t\t\t\t{TGT} = {{
\t\t\t\t\t\tCreatedOnToolsVersion = 16.0;
\t\t\t\t\t}};
\t\t\t\t}};
\t\t\t}};
\t\t\tbuildConfigurationList = {PCL} /* Build configuration list for PBXProject "{T}" */;
\t\t\tcompatibilityVersion = "Xcode 14.0";
\t\t\tdevelopmentRegion = ru;
\t\t\thasScannedForEncodings = 0;
\t\t\tknownRegions = (
\t\t\t\ten,
\t\t\t\tru,
\t\t\t\tBase,
\t\t\t);
\t\t\tmainGroup = {MAIN};
\t\t\tproductRefGroup = {PRODG} /* Products */;
\t\t\tprojectDirPath = "";
\t\t\tprojectRoot = "";
\t\t\ttargets = (
\t\t\t\t{TGT} /* {T} */,
\t\t\t);
\t\t}};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
\t\t{RES} /* Resources */ = {{
\t\t\tisa = PBXResourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
\t\t\t);
\t\t\trunOnlyForDeploymentPostprocessing = 0;
\t\t}};
/* End PBXResourcesBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
\t\t{SRC} /* Sources */ = {{
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tbuildActionMask = 2147483647;
\t\t\tfiles = (
""")
for f in sources: a(f"\t\t\t\t{gid('bf'+f)} /* {f} in Sources */,\n")
a("\t\t\t);\n\t\t\trunOnlyForDeploymentPostprocessing = 0;\n\t\t};\n/* End PBXSourcesBuildPhase section */\n\n/* Begin XCBuildConfiguration section */\n")
common = {
 "ALWAYS_SEARCH_USER_PATHS":"NO","CLANG_ENABLE_MODULES":"YES","CLANG_ENABLE_OBJC_ARC":"YES",
 "CLANG_WARN_DOCUMENTATION_COMMENTS":"YES","CLANG_WARN_UNGUARDED_AVAILABILITY":"YES_AGGRESSIVE",
 "COPY_PHASE_STRIP":"NO","ENABLE_STRICT_OBJC_MSGSEND":"YES","GCC_C_LANGUAGE_STANDARD":"gnu17",
 "GCC_WARN_UNUSED_VARIABLE":"YES","MACOSX_DEPLOYMENT_TARGET":"13.0","SDKROOT":"macosx",
 "SWIFT_VERSION":"5.0",
}
def conf(id_, name, settings):
    a(f"\t\t{id_} /* {name} */ = {{\n\t\t\tisa = XCBuildConfiguration;\n\t\t\tbuildSettings = {{\n")
    for k in sorted(settings):
        v = settings[k]
        if isinstance(v, list):
            a(f"\t\t\t\t{k} = (\n" + "".join(f"\t\t\t\t\t\"{x}\",\n" for x in v) + "\t\t\t\t);\n")
        else:
            vs = v if (v.replace("_","").replace(".","").isalnum() and v) else f"\"{v}\""
            a(f"\t\t\t\t{k} = {vs};\n")
    a(f"\t\t\t}};\n\t\t\tname = {name};\n\t\t}};\n")
pd = dict(common, DEBUG_INFORMATION_FORMAT="dwarf", ENABLE_TESTABILITY="YES", GCC_OPTIMIZATION_LEVEL="0",
          ONLY_ACTIVE_ARCH="YES", SWIFT_ACTIVE_COMPILATION_CONDITIONS="DEBUG", SWIFT_OPTIMIZATION_LEVEL="-Onone",
          GCC_PREPROCESSOR_DEFINITIONS=["DEBUG=1","$(inherited)"])
pr = dict(common, DEBUG_INFORMATION_FORMAT="dwarf-with-dsym", SWIFT_COMPILATION_MODE="wholemodule",
          SWIFT_OPTIMIZATION_LEVEL="-O")
tgt = {
 "CODE_SIGN_IDENTITY":"-","CODE_SIGN_STYLE":"Manual","DEVELOPMENT_TEAM":"",
 "COMBINE_HIDPI_IMAGES":"YES","CURRENT_PROJECT_VERSION":"2","MARKETING_VERSION":"1.1.0",
 "ENABLE_APP_SANDBOX":"NO","ENABLE_HARDENED_RUNTIME":"NO","GENERATE_INFOPLIST_FILE":"NO",
 "INFOPLIST_FILE":f"{T}/Info.plist","LD_RUNPATH_SEARCH_PATHS":["$(inherited)","@executable_path/../Frameworks"],
 "OTHER_LDFLAGS":["-framework","CoreFoundation","-framework","ApplicationServices","-framework","IOKit"],
 "PRODUCT_BUNDLE_IDENTIFIER":"local.TrackpadMiddleDrag","PRODUCT_NAME":"$(TARGET_NAME)",
 "SWIFT_OBJC_BRIDGING_HEADER":f"{T}/{T}-Bridging-Header.h","SWIFT_EMIT_LOC_STRINGS":"NO",
}
conf(PD,"Debug",pd); conf(PR,"Release",pr); conf(TD,"Debug",tgt); conf(TR,"Release",tgt)
a("/* End XCBuildConfiguration section */\n\n/* Begin XCConfigurationList section */\n")
for cl, label, d, r in [(PCL,f'PBXProject "{T}"',PD,PR),(TCL,f'PBXNativeTarget "{T}"',TD,TR)]:
    a(f"\t\t{cl} /* Build configuration list for {label} */ = {{\n\t\t\tisa = XCConfigurationList;\n\t\t\tbuildConfigurations = (\n\t\t\t\t{d} /* Debug */,\n\t\t\t\t{r} /* Release */,\n\t\t\t);\n\t\t\tdefaultConfigurationIsVisible = 0;\n\t\t\tdefaultConfigurationName = Release;\n\t\t}};\n")
a(f"/* End XCConfigurationList section */\n\t}};\n\trootObject = {P} /* Project object */;\n}}\n")
open(out,"w").write("".join(L))
print("target id", TGT)
