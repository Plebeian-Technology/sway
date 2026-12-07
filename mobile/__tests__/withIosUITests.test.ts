import * as fs from "fs";
import * as os from "os";
import * as path from "path";

import { compileModsAsync, IOSConfig, XML } from "expo/config-plugins";
import type { ExpoConfig } from "expo/config";

import {
    addUITestsTarget,
    patchAppDelegate,
    patchBundleScriptForUITest,
    patchSceneDelegate,
    patchSchemeForUITests,
    withIosUITests,
} from "../plugins/withIosUITests.ts";

const APP_DELEGATE_FIXTURE = `internal import Expo
import React
import ReactAppDependencyProvider

@main
class AppDelegate: ExpoAppDelegate, ExpoReactNativeFactoryProvider {
  var window: UIWindow?

  var reactNativeDelegate: ExpoReactNativeFactoryDelegate?
  var reactNativeFactory: RCTReactNativeFactory?

  public override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    let delegate = ReactNativeDelegate()
    let factory = ExpoReactNativeFactory(delegate: delegate)
    delegate.dependencyProvider = RCTAppDependencyProvider()

    reactNativeDelegate = delegate
    reactNativeFactory = factory

    // The window is created and React Native is started by \`SceneDelegate\` under the
    // scene-based life cycle (required by the iOS 27 SDK).
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }
}

class ReactNativeDelegate: ExpoReactNativeFactoryDelegate {
  override func sourceURL(for bridge: RCTBridge) -> URL? {
    bridge.bundleURL ?? bundleURL()
  }

  override func bundleURL() -> URL? {
#if DEBUG
    return RCTBundleURLProvider.sharedSettings().jsBundleURL(forBundleRoot: ".expo/.virtual-metro-entry")
#else
    return Bundle.main.url(forResource: "main", withExtension: "jsbundle")
#endif
  }
}
`;

const SCENE_DELEGATE_FIXTURE = `internal import Expo

@objc(SceneDelegate)
class SceneDelegate: ExpoAppSceneDelegate {
  // Extension point for config plugins.
}
`;

const RAW_BUNDLE_SCRIPT_FIXTURE = [
    'if [[ -f "$PODS_ROOT/../.xcode.env" ]]; then',
    '  source "$PODS_ROOT/../.xcode.env"',
    "fi",
    "",
    'if [[ "$CONFIGURATION" = *Debug* ]]; then',
    "  export SKIP_BUNDLING=1",
    "fi",
    'if [[ -z "$ENTRY_FILE" ]]; then',
    '  export ENTRY_FILE="index.js"',
    "fi",
    "",
    "`\"$NODE_BINARY\" --print \"require('path').dirname(require.resolve('react-native/package.json')) + '/scripts/react-native-xcode.sh'\"`",
    "",
].join("\n");

const PBXPROJ_ESCAPED_BUNDLE_SCRIPT_FIXTURE =
    '"' + RAW_BUNDLE_SCRIPT_FIXTURE.replace(/"/g, '\\"').replace(/\n/g, "\\n") + '"';

const SCHEME_FIXTURE = `<?xml version="1.0" encoding="UTF-8"?>
<Scheme
   LastUpgradeVersion = "1130"
   version = "1.3">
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
               BlueprintIdentifier = "13B07F861A680F5B00A75B9A"
               BuildableName = "Sway.app"
               BlueprintName = "Sway"
               ReferencedContainer = "container:Sway.xcodeproj">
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
         <TestableReference
            skipped = "NO">
            <BuildableReference
               BuildableIdentifier = "primary"
               BlueprintIdentifier = "00E356ED1AD99517003FC87E"
               BuildableName = "SwayTests.xctest"
               BlueprintName = "SwayTests"
               ReferencedContainer = "container:Sway.xcodeproj">
            </BuildableReference>
         </TestableReference>
      </Testables>
   </TestAction>
   <LaunchAction
      buildConfiguration = "Debug"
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
            BlueprintIdentifier = "13B07F861A680F5B00A75B9A"
            BuildableName = "Sway.app"
            BlueprintName = "Sway"
            ReferencedContainer = "container:Sway.xcodeproj">
         </BuildableReference>
      </BuildableProductRunnable>
   </LaunchAction>
   <ArchiveAction
      buildConfiguration = "Release"
      revealArchiveInOrganizer = "YES">
   </ArchiveAction>
</Scheme>
`;

const MINIMAL_PBXPROJ_FIXTURE = `// !$*UTF8*$!
{
	archiveVersion = 1;
	classes = {
	};
	objectVersion = 54;
	objects = {

/* Begin PBXBuildFile section */
		F11748422D0307B40044C1D9 /* AppDelegate.swift in Sources */ = {isa = PBXBuildFile; fileRef = F11748412D0307B40044C1D9 /* AppDelegate.swift */; };
/* End PBXBuildFile section */

/* Begin PBXFileReference section */
		13B07F961A680F5B00A75B9A /* Sway.app */ = {isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = Sway.app; sourceTree = BUILT_PRODUCTS_DIR; };
		F11748412D0307B40044C1D9 /* AppDelegate.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; name = AppDelegate.swift; path = Sway/AppDelegate.swift; sourceTree = "<group>"; };
/* End PBXFileReference section */

/* Begin PBXFrameworksBuildPhase section */
		13B07F8C1A680F5B00A75B9A /* Frameworks */ = {
			isa = PBXFrameworksBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXFrameworksBuildPhase section */

/* Begin PBXGroup section */
		13B07FAE1A68108700A75B9A /* Sway */ = {
			isa = PBXGroup;
			children = (
				F11748412D0307B40044C1D9 /* AppDelegate.swift */,
			);
			name = Sway;
			sourceTree = "<group>";
		};
		83CBB9F61A601CBA00E9B192 = {
			isa = PBXGroup;
			children = (
				13B07FAE1A68108700A75B9A /* Sway */,
				83CBBA001A601CBA00E9B192 /* Products */,
			);
			sourceTree = "<group>";
		};
		83CBBA001A601CBA00E9B192 /* Products */ = {
			isa = PBXGroup;
			children = (
				13B07F961A680F5B00A75B9A /* Sway.app */,
			);
			name = Products;
			sourceTree = "<group>";
		};
/* End PBXGroup section */

/* Begin PBXNativeTarget section */
		13B07F861A680F5B00A75B9A /* Sway */ = {
			isa = PBXNativeTarget;
			buildConfigurationList = 13B07F931A680F5B00A75B9A /* Build configuration list for PBXNativeTarget "Sway" */;
			buildPhases = (
				13B07F871A680F5B00A75B9A /* Sources */,
				13B07F8C1A680F5B00A75B9A /* Frameworks */,
				13B07F8E1A680F5B00A75B9A /* Resources */,
				00DD1BFF1BD5951E006B06BC /* Bundle React Native code and images */,
			);
			buildRules = (
			);
			dependencies = (
			);
			name = Sway;
			productName = Sway;
			productReference = 13B07F961A680F5B00A75B9A /* Sway.app */;
			productType = "com.apple.product-type.application";
		};
/* End PBXNativeTarget section */

/* Begin PBXProject section */
		83CBB9F71A601CBA00E9B192 /* Project object */ = {
			isa = PBXProject;
			attributes = {
				LastUpgradeCheck = 1130;
				TargetAttributes = {
					13B07F861A680F5B00A75B9A = {
						LastSwiftMigration = 1250;
					};
				};
			};
			buildConfigurationList = 83CBB9FA1A601CBA00E9B192 /* Build configuration list for PBXProject "Sway" */;
			compatibilityVersion = "Xcode 3.2";
			developmentRegion = en;
			hasScannedForEncodings = 0;
			knownRegions = (
				en,
				Base,
			);
			mainGroup = 83CBB9F61A601CBA00E9B192;
			productRefGroup = 83CBBA001A601CBA00E9B192 /* Products */;
			projectDirPath = "";
			projectRoot = "";
			targets = (
				13B07F861A680F5B00A75B9A /* Sway */,
			);
		};
/* End PBXProject section */

/* Begin PBXResourcesBuildPhase section */
		13B07F8E1A680F5B00A75B9A /* Resources */ = {
			isa = PBXResourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXResourcesBuildPhase section */

/* Begin PBXShellScriptBuildPhase section */
		00DD1BFF1BD5951E006B06BC /* Bundle React Native code and images */ = {
			isa = PBXShellScriptBuildPhase;
			alwaysOutOfDate = 1;
			buildActionMask = 2147483647;
			files = (
			);
			inputPaths = (
			);
			name = "Bundle React Native code and images";
			outputPaths = (
			);
			runOnlyForDeploymentPostprocessing = 0;
			shellPath = /bin/sh;
			shellScript = ${PBXPROJ_ESCAPED_BUNDLE_SCRIPT_FIXTURE};
		};
/* End PBXShellScriptBuildPhase section */

/* Begin PBXSourcesBuildPhase section */
		13B07F871A680F5B00A75B9A /* Sources */ = {
			isa = PBXSourcesBuildPhase;
			buildActionMask = 2147483647;
			files = (
				F11748422D0307B40044C1D9 /* AppDelegate.swift in Sources */,
			);
			runOnlyForDeploymentPostprocessing = 0;
		};
/* End PBXSourcesBuildPhase section */

/* Begin XCBuildConfiguration section */
		13B07F941A680F5B00A75B9A /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				INFOPLIST_FILE = Sway/Info.plist;
				IPHONEOS_DEPLOYMENT_TARGET = 15.1;
				PRODUCT_BUNDLE_IDENTIFIER = vote.sway.app;
				PRODUCT_NAME = "Sway";
				SWIFT_VERSION = 5.0;
			};
			name = Debug;
		};
		13B07F951A680F5B00A75B9A /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				INFOPLIST_FILE = Sway/Info.plist;
				IPHONEOS_DEPLOYMENT_TARGET = 15.1;
				PRODUCT_BUNDLE_IDENTIFIER = vote.sway.app;
				PRODUCT_NAME = "Sway";
				SWIFT_VERSION = 5.0;
			};
			name = Release;
		};
		83CBBA201A601CBA00E9B192 /* Debug */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				IPHONEOS_DEPLOYMENT_TARGET = 15.1;
			};
			name = Debug;
		};
		83CBBA211A601CBA00E9B192 /* Release */ = {
			isa = XCBuildConfiguration;
			buildSettings = {
				IPHONEOS_DEPLOYMENT_TARGET = 15.1;
			};
			name = Release;
		};
/* End XCBuildConfiguration section */

/* Begin XCConfigurationList section */
		13B07F931A680F5B00A75B9A /* Build configuration list for PBXNativeTarget "Sway" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				13B07F941A680F5B00A75B9A /* Debug */,
				13B07F951A680F5B00A75B9A /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
		83CBB9FA1A601CBA00E9B192 /* Build configuration list for PBXProject "Sway" */ = {
			isa = XCConfigurationList;
			buildConfigurations = (
				83CBBA201A601CBA00E9B192 /* Debug */,
				83CBBA211A601CBA00E9B192 /* Release */,
			);
			defaultConfigurationIsVisible = 0;
			defaultConfigurationName = Release;
		};
/* End XCConfigurationList section */
	};
	rootObject = 83CBB9F71A601CBA00E9B192 /* Project object */;
}
`;

const tempDirs: string[] = [];

const makeTempProjectRoot = (pbxprojContents: string): string => {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), "sway-uitests-plugin-"));
    tempDirs.push(dir);
    const xcodeprojDir = path.join(dir, "ios", "Sway.xcodeproj");
    fs.mkdirSync(xcodeprojDir, { recursive: true });
    fs.writeFileSync(path.join(xcodeprojDir, "project.pbxproj"), pbxprojContents, "utf8");
    return dir;
};

afterEach(() => {
    while (tempDirs.length > 0) {
        const dir = tempDirs.pop();
        if (dir) {
            fs.rmSync(dir, { recursive: true, force: true });
        }
    }
});

describe("withIosUITests", () => {
    describe("patchAppDelegate", () => {
        it("injects DEBUG-only embedded bundle fallback inside bundleURL()", () => {
            const patched = patchAppDelegate(APP_DELEGATE_FIXTURE);

            expect(patched).toContain("// sway: uitest embedded bundle");
            expect(patched).toContain(
                'ProcessInfo.processInfo.environment["SWAY_UITEST_EMBEDDED_BUNDLE"] == "1" || ProcessInfo.processInfo.environment["SWAY_UITEST_API_URL"] != nil',
            );
            expect(patched).toContain('Bundle.main.url(forResource: "main", withExtension: "jsbundle")');
            expect(patched).toContain(
                'RCTBundleURLProvider.sharedSettings().jsBundleURL(forBundleRoot: ".expo/.virtual-metro-entry")',
            );

            const bundleSection = patched.slice(patched.indexOf("override func bundleURL() -> URL?"));
            const debugIdx = bundleSection.indexOf("#if DEBUG");
            const elseIdx = bundleSection.indexOf("#else");
            const endifIdx = bundleSection.indexOf("#endif");
            expect(debugIdx).toBeGreaterThan(-1);
            expect(elseIdx).toBeGreaterThan(debugIdx);
            expect(endifIdx).toBeGreaterThan(elseIdx);

            const debugBlock = bundleSection.slice(debugIdx, elseIdx);
            const releaseBlock = bundleSection.slice(elseIdx, endifIdx);
            expect(debugBlock).toContain("SWAY_UITEST_EMBEDDED_BUNDLE");
            expect(releaseBlock).not.toContain("SWAY_UITEST_");
        });

        it("is idempotent on re-run", () => {
            const once = patchAppDelegate(APP_DELEGATE_FIXTURE);
            const twice = patchAppDelegate(once);
            expect(twice).toBe(once);
        });

        it("throws loudly when bundleURL() anchor is missing", () => {
            const missingBundleUrl = APP_DELEGATE_FIXTURE.replace(
                "override func bundleURL() -> URL?",
                "func otherURL() -> URL?",
            );
            expect(() => patchAppDelegate(missingBundleUrl)).toThrow(/bundleURL/);
        });
    });

    describe("patchSceneDelegate", () => {
        it("injects DEBUG-only SWAY_UITEST_ initialProperties bridge in SceneDelegate", () => {
            const patched = patchSceneDelegate(SCENE_DELEGATE_FIXTURE);

            expect(patched).toContain("// sway: uitest launch bridge");
            expect(patched).toContain("override var initialProperties: [AnyHashable: Any]?");
            expect(patched).toContain("var uitestEnv: [String: String] = ProcessInfo.processInfo.environment.filter");
            expect(patched).toContain('hasPrefix("SWAY_UITEST_")');
            expect(patched).toContain("if uitestEnv.isEmpty {");
            expect(patched).toContain('uitestEnv["SWAY_UITEST_NATIVE_DEBUG"] = "1"');
            expect(patched).toContain('return ["swayUITest": uitestEnv]');

            const debugIdx = patched.indexOf("#if DEBUG");
            const endifIdx = patched.indexOf("#endif");
            expect(debugIdx).toBeGreaterThan(-1);
            expect(endifIdx).toBeGreaterThan(debugIdx);
            const debugBlock = patched.slice(debugIdx, endifIdx);
            expect(debugBlock).toContain('uitestEnv["SWAY_UITEST_NATIVE_DEBUG"] = "1"');
            expect(patched.slice(endifIdx)).not.toContain("SWAY_UITEST_");
        });

        it("is idempotent on re-run", () => {
            const once = patchSceneDelegate(SCENE_DELEGATE_FIXTURE);
            const twice = patchSceneDelegate(once);
            expect(twice).toBe(once);
        });

        it("throws loudly when SceneDelegate class anchor is missing", () => {
            expect(() => patchSceneDelegate("class OtherDelegate {}")).toThrow(/SceneDelegate/);
        });
    });

    describe("patchBundleScriptForUITest", () => {
        it("injects SWAY_UITEST_EMBEDDED_BUNDLE guard in raw shell script and is idempotent", () => {
            const patched = patchBundleScriptForUITest(RAW_BUNDLE_SCRIPT_FIXTURE);

            expect(patched).toContain("# sway: uitest embed bundle");
            expect(patched).toContain('if [[ "${SWAY_UITEST_EMBEDDED_BUNDLE:-}" = "1" ]]; then');
            expect(patched).toContain("  unset SKIP_BUNDLING");
            expect(patched).toContain("  export CONFIGURATION=Release");
            expect(patched).not.toContain("FORCE_BUNDLING=1");
            expect(patched.indexOf("# sway: uitest embed bundle")).toBeGreaterThan(
                patched.indexOf("export SKIP_BUNDLING=1\nfi"),
            );
            expect(patchBundleScriptForUITest(patched)).toBe(patched);
        });

        it("handles pbxproj-quoted escaped shellScript strings cleanly and is idempotent", () => {
            const patched = patchBundleScriptForUITest(PBXPROJ_ESCAPED_BUNDLE_SCRIPT_FIXTURE);

            expect(patched.startsWith('"')).toBe(true);
            expect(patched.endsWith('"')).toBe(true);
            expect(patched).toContain("# sway: uitest embed bundle");
            expect(patched).toContain('\\"\\${SWAY_UITEST_EMBEDDED_BUNDLE:-}\\"'.replace("\\$", "$"));
            expect(patched).toContain("unset SKIP_BUNDLING\\n  export CONFIGURATION=Release\\nfi");
            expect(patched).not.toContain("FORCE_BUNDLING=1");
            expect(patched).toContain("export SKIP_BUNDLING=1\\nfi\\n# sway: uitest embed bundle");
            expect(patched).not.toContain("\n");
            expect(patchBundleScriptForUITest(patched)).toBe(patched);
        });

        it("falls back to injecting before .xcode.env / react-native-xcode.sh when SKIP_BUNDLING is absent", () => {
            const fallbackScript = [
                'if [[ -f "$PODS_ROOT/../.xcode.env" ]]; then',
                '  source "$PODS_ROOT/../.xcode.env"',
                "fi",
                "`\"$NODE_BINARY\" --print \"require('path').dirname(require.resolve('react-native/package.json')) + '/scripts/react-native-xcode.sh'\"`",
            ].join("\n");

            const patched = patchBundleScriptForUITest(fallbackScript);
            expect(patched).toContain("# sway: uitest embed bundle");
            expect(patched.indexOf("# sway: uitest embed bundle")).toBeLessThan(
                patched.indexOf("react-native-xcode.sh"),
            );
        });

        it("throws when no expected anchor is present", () => {
            expect(() => patchBundleScriptForUITest("echo hello\n")).toThrow();
        });
    });

    describe("addUITestsTarget", () => {
        it("creates SwayUITests target with correct productType, settings, dependency direction, Swift files, and bundle script patch", () => {
            const root = makeTempProjectRoot(MINIMAL_PBXPROJ_FIXTURE);
            const project = IOSConfig.XcodeUtils.getPbxproj(root);

            const targetUuid = addUITestsTarget(project, {
                bundleId: "vote.sway.app",
                developmentTeam: "Y3CGLT6SU7",
                deploymentTarget: "16.4",
                swiftFiles: ["../ios-uitests/Helpers/AppHelper.swift", "../ios-uitests/AuthUITests.swift"],
            });

            expect(targetUuid).toMatch(/^[A-F0-9]{24}$/);

            const nativeTargets = IOSConfig.Target.getNativeTargets(project);
            const swayEntry = nativeTargets.find(([, t]) => IOSConfig.XcodeUtils.unquote(t.name) === "Sway");
            const uiTestEntry = nativeTargets.find(([id]) => id === targetUuid);

            expect(swayEntry).toBeDefined();
            expect(uiTestEntry).toBeDefined();
            const [swayUuid, swayTarget] = swayEntry!;
            const [, uiTestTarget] = uiTestEntry!;

            expect(IOSConfig.XcodeUtils.unquote(uiTestTarget.name)).toBe("SwayUITests");
            expect(IOSConfig.XcodeUtils.unquote(uiTestTarget.productType)).toBe(
                "com.apple.product-type.bundle.ui-testing",
            );

            // Product reference in Products group, NOT in PBXBuildFile
            const productFileRef = project.pbxFileReferenceSection()[uiTestTarget.productReference];
            expect(productFileRef).toBeDefined();
            expect(productFileRef.explicitFileType).toBe('"wrapper.cfbundle"');
            expect(productFileRef.includeInIndex).toBe(0);
            expect(IOSConfig.XcodeUtils.unquote(productFileRef.path)).toBe("SwayUITests.xctest");
            expect(productFileRef.sourceTree).toBe("BUILT_PRODUCTS_DIR");

            const productsGroup = project.pbxGroupByName("Products");
            expect(
                productsGroup.children.some((c: { value: string }) => c.value === uiTestTarget.productReference),
            ).toBe(true);
            const buildFiles = Object.entries(project.pbxBuildFileSection())
                .filter(IOSConfig.XcodeUtils.isNotComment)
                .map(([, v]) => v as { fileRef: string });
            expect(buildFiles.some((bf) => bf.fileRef === uiTestTarget.productReference)).toBe(false);

            // Build configurations
            const configs = IOSConfig.XcodeUtils.getBuildConfigurationsForListId(
                project,
                uiTestTarget.buildConfigurationList,
            );
            const debugConfig = configs.find(([, c]) => IOSConfig.XcodeUtils.unquote(c.name) === "Debug")?.[1];
            const releaseConfig = configs.find(([, c]) => IOSConfig.XcodeUtils.unquote(c.name) === "Release")?.[1];
            expect(debugConfig).toBeDefined();
            expect(releaseConfig).toBeDefined();

            for (const cfg of [debugConfig!, releaseConfig!]) {
                expect(cfg.buildSettings.INFOPLIST_FILE).toBeUndefined();
                expect(cfg.buildSettings.GENERATE_INFOPLIST_FILE).toBe("YES");
                expect(cfg.buildSettings.USES_XCTRUNNER).toBe("YES");
                expect(cfg.buildSettings.TEST_TARGET_NAME).toBe("Sway");
                expect(cfg.buildSettings.PRODUCT_BUNDLE_IDENTIFIER).toBe('"vote.sway.app.uitests"');
                expect(cfg.buildSettings.DEVELOPMENT_TEAM).toBe("Y3CGLT6SU7");
                expect(cfg.buildSettings.IPHONEOS_DEPLOYMENT_TARGET).toBe("16.4");
                expect(cfg.buildSettings.ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES).toBe("YES");
                expect(cfg.buildSettings.CODE_SIGN_STYLE).toBe("Automatic");
                expect(cfg.buildSettings.SWIFT_VERSION).toBe("5.0");
                expect(cfg.buildSettings.MARKETING_VERSION).toBe("1.0");
                expect(cfg.buildSettings.CURRENT_PROJECT_VERSION).toBe(1);
            }

            expect(debugConfig!.buildSettings.ENABLE_TESTABILITY).toBe("YES");
            expect(debugConfig!.buildSettings.ONLY_ACTIVE_ARCH).toBe("YES");
            expect(debugConfig!.buildSettings.SWIFT_OPTIMIZATION_LEVEL).toBe('"-Onone"');
            expect(debugConfig!.buildSettings.SWIFT_ACTIVE_COMPILATION_CONDITIONS).toBe('"$(inherited) DEBUG"');
            expect(debugConfig!.buildSettings.GCC_PREPROCESSOR_DEFINITIONS).toEqual(['"DEBUG=1"', '"$(inherited)"']);
            expect(releaseConfig!.buildSettings.ENABLE_TESTABILITY).toBeUndefined();
            expect(releaseConfig!.buildSettings.GCC_PREPROCESSOR_DEFINITIONS).toBeUndefined();

            // Dependency direction: SwayUITests -> Sway, NEVER Sway -> SwayUITests
            expect(swayTarget.dependencies).toEqual([]);
            expect(uiTestTarget.dependencies).toHaveLength(1);
            const depUuid = uiTestTarget.dependencies[0].value;
            const targetDep = project.hash.project.objects.PBXTargetDependency[depUuid];
            expect(targetDep.target).toBe(swayUuid);

            // Project section & TestTargetID attribute
            const { firstProject } = project.getFirstProject();
            const targetIds = firstProject.targets.map((t: { value: string }) => t.value);
            expect(targetIds).toEqual([swayUuid, targetUuid]);
            expect(firstProject.attributes.TargetAttributes[targetUuid].TestTargetID).toBe(swayUuid);

            // Group & Swift source files
            const uiTestGroupKey = project.findPBXGroupKey({ name: "SwayUITests" });
            expect(uiTestGroupKey).toBeDefined();
            const uiTestGroup = project.getPBXGroupByKey(uiTestGroupKey);
            expect(uiTestGroup.path).toBeUndefined();
            expect(uiTestGroup.sourceTree).toBe('"<group>"');
            expect(uiTestGroup.children.map((c: { comment: string }) => c.comment)).toEqual([
                "AuthUITests.swift",
                "AppHelper.swift",
            ]);

            // Bundle script phase patched on Sway
            const bundlePhase = project.hash.project.objects.PBXShellScriptBuildPhase["00DD1BFF1BD5951E006B06BC"];
            expect(bundlePhase.shellScript).toContain("# sway: uitest embed bundle");

            // Serializes and re-parses cleanly without `= undefined;`
            const written = project.writeSync();
            expect(written).not.toContain("= undefined;");
            fs.writeFileSync(path.join(root, "ios", "Sway.xcodeproj", "project.pbxproj"), written, "utf8");
            const reparsed = IOSConfig.XcodeUtils.getPbxproj(root);
            expect(IOSConfig.Target.findNativeTargetByName(reparsed, "SwayUITests")).toBeDefined();
        });

        it("omits DEVELOPMENT_TEAM when undefined and is idempotent while adding new Swift files", () => {
            const root = makeTempProjectRoot(MINIMAL_PBXPROJ_FIXTURE);
            const project = IOSConfig.XcodeUtils.getPbxproj(root);

            const firstUuid = addUITestsTarget(project, {
                bundleId: "app.example.test",
                swiftFiles: ["../ios-uitests/AuthUITests.swift"],
            });

            const secondUuid = addUITestsTarget(project, {
                bundleId: "app.example.test",
                swiftFiles: ["../ios-uitests/AuthUITests.swift", "../ios-uitests/FeedUITests.swift"],
            });

            expect(secondUuid).toBe(firstUuid);

            const uiTestsTargets = IOSConfig.Target.getNativeTargets(project).filter(
                ([, t]) => IOSConfig.XcodeUtils.unquote(t.name) === "SwayUITests",
            );
            expect(uiTestsTargets).toHaveLength(1);

            const [, uiTestTarget] = uiTestsTargets[0];
            expect(uiTestTarget.dependencies).toHaveLength(1);

            const configs = IOSConfig.XcodeUtils.getBuildConfigurationsForListId(
                project,
                uiTestTarget.buildConfigurationList,
            );
            for (const [, cfg] of configs) {
                expect(cfg.buildSettings.DEVELOPMENT_TEAM).toBeUndefined();
            }

            const sourcesPhase = project.pbxSourcesBuildPhaseObj(firstUuid);
            expect(sourcesPhase.files).toHaveLength(2);
            expect(sourcesPhase.files.map((f: { comment: string }) => f.comment)).toEqual([
                "AuthUITests.swift in Sources",
                "FeedUITests.swift in Sources",
            ]);
        });

        it("patches a copy of the real Sway project.pbxproj cleanly when present on disk", () => {
            const realPbxproj = path.resolve(__dirname, "../ios/Sway.xcodeproj/project.pbxproj");
            if (!fs.existsSync(realPbxproj)) {
                return;
            }

            const root = makeTempProjectRoot(fs.readFileSync(realPbxproj, "utf8"));
            const project = IOSConfig.XcodeUtils.getPbxproj(root);

            const targetUuid = addUITestsTarget(project, {
                bundleId: "vote.sway.app",
                developmentTeam: "Y3CGLT6SU7",
                swiftFiles: ["../ios-uitests/AuthUITests.swift"],
            });

            const written = project.writeSync();
            expect(written).not.toContain("= undefined;");
            fs.writeFileSync(path.join(root, "ios", "Sway.xcodeproj", "project.pbxproj"), written, "utf8");
            const reparsed = IOSConfig.XcodeUtils.getPbxproj(root);
            const [foundUuid] = IOSConfig.Target.findNativeTargetByName(reparsed, "SwayUITests");
            expect(foundUuid).toBe(targetUuid);
        });
    });

    describe("patchSchemeForUITests", () => {
        it("replaces stale SwayTests.xctest with SwayUITests.xctest and leaves BuildActionEntries untouched", async () => {
            const targetUuid = "AABBCCDDEEFF001122334455";
            const patched = await patchSchemeForUITests(SCHEME_FIXTURE, targetUuid);

            expect(patched.startsWith('<?xml version="1.0" encoding="UTF-8"?>\n')).toBe(true);
            expect(patched).not.toContain("00E356ED1AD99517003FC87E");
            expect(patched).not.toContain("SwayTests.xctest");
            expect(patched).toContain('BuildableName="SwayUITests.xctest"');
            expect(patched).toContain(`BlueprintIdentifier="${targetUuid}"`);

            const parsed = await XML.parseXMLAsync(patched);
            const buildEntries = (parsed.Scheme as Record<string, unknown[]>).BuildAction[0] as Record<
                string,
                unknown[]
            >;
            const entries = (buildEntries.BuildActionEntries[0] as Record<string, unknown[]>).BuildActionEntry;
            expect(entries).toHaveLength(1);

            const twice = await patchSchemeForUITests(patched, targetUuid);
            expect(twice).toBe(patched);
        });

        it("throws when TestAction is missing", async () => {
            await expect(patchSchemeForUITests("<Scheme></Scheme>", "AABBCCDDEEFF001122334455")).rejects.toThrow(
                /TestAction/,
            );
        });
    });

    describe("withIosUITests plugin pipeline", () => {
        it("wires AppDelegate, SceneDelegate, pbxproj, and xcscheme end-to-end and handles missing ios-uitests dir gracefully", async () => {
            const root = makeTempProjectRoot(MINIMAL_PBXPROJ_FIXTURE);
            const appDelegatePath = path.join(root, "ios", "Sway", "AppDelegate.swift");
            const sceneDelegatePath = path.join(root, "ios", "Sway", "SceneDelegate.swift");
            const schemeDir = path.join(root, "ios", "Sway.xcodeproj", "xcshareddata", "xcschemes");
            const schemePath = path.join(schemeDir, "Sway.xcscheme");

            fs.mkdirSync(path.dirname(appDelegatePath), { recursive: true });
            fs.mkdirSync(schemeDir, { recursive: true });
            fs.writeFileSync(appDelegatePath, APP_DELEGATE_FIXTURE, "utf8");
            fs.writeFileSync(sceneDelegatePath, SCENE_DELEGATE_FIXTURE, "utf8");
            fs.writeFileSync(schemePath, SCHEME_FIXTURE, "utf8");

            const createBaseConfig = (): ExpoConfig => ({
                name: "Sway",
                slug: "sway-mobile",
                ios: {
                    bundleIdentifier: "app.example.test",
                },
                plugins: [
                    [
                        "expo-build-properties",
                        {
                            ios: { deploymentTarget: "16.4" },
                        },
                    ],
                ],
            });

            // First run: no ios-uitests directory yet -> gracefully uses []
            await compileModsAsync(withIosUITests(createBaseConfig()), {
                projectRoot: root,
                platforms: ["ios"],
            });

            const updatedAppDelegate = fs.readFileSync(appDelegatePath, "utf8");
            expect(updatedAppDelegate).toContain("// sway: uitest embedded bundle");

            const updatedSceneDelegate = fs.readFileSync(sceneDelegatePath, "utf8");
            expect(updatedSceneDelegate).toContain("// sway: uitest launch bridge");

            const project = IOSConfig.XcodeUtils.getPbxproj(root);
            const [targetUuid] = IOSConfig.Target.findNativeTargetByName(project, "SwayUITests");
            expect(targetUuid).toMatch(/^[A-F0-9]{24}$/);

            const updatedScheme = fs.readFileSync(schemePath, "utf8");
            expect(updatedScheme).toContain(`BlueprintIdentifier="${targetUuid}"`);
            expect(updatedScheme).not.toContain("SwayTests.xctest");

            // Second run: with ios-uitests/*.swift present -> discovers and adds Swift files idempotently
            const uiTestsDir = path.join(root, "ios-uitests", "Support");
            fs.mkdirSync(uiTestsDir, { recursive: true });
            fs.writeFileSync(path.join(root, "ios-uitests", "SmokeUITests.swift"), "import XCTest\n", "utf8");
            fs.writeFileSync(path.join(uiTestsDir, "Harness.swift"), "import XCTest\n", "utf8");

            await compileModsAsync(withIosUITests(createBaseConfig()), {
                projectRoot: root,
                platforms: ["ios"],
            });

            const reparsed = IOSConfig.XcodeUtils.getPbxproj(root);
            const [secondUuid] = IOSConfig.Target.findNativeTargetByName(reparsed, "SwayUITests");
            expect(secondUuid).toBe(targetUuid);

            const sources = reparsed.pbxSourcesBuildPhaseObj(targetUuid);
            expect(sources.files.map((f: { comment: string }) => f.comment)).toEqual([
                "SmokeUITests.swift in Sources",
                "Harness.swift in Sources",
            ]);
        });
    });
});
