// @lat: [[mobile-expo-config#Why SwayUITests lives in an Expo config plugin]]
import * as fs from "fs";
import * as path from "path";

import type { ExpoConfig } from "expo/config";
import {
    IOSConfig,
    withAppDelegate,
    withDangerousMod,
    withFinalizedMod,
    withXcodeProject,
    XML,
} from "expo/config-plugins";
import type { ConfigPlugin, XcodeProject } from "expo/config-plugins";

const APP_DELEGATE_MARKER = "// sway: uitest embedded bundle";
const SCENE_DELEGATE_MARKER = "// sway: uitest launch bridge";
const BUNDLE_SCRIPT_MARKER = "# sway: uitest embed bundle";
const BUNDLE_URL_ANCHOR = "override func bundleURL() -> URL?";
const BUNDLE_PHASE_NAME = "Bundle React Native code and images";
const STALE_UNIT_TEST_BLUEPRINT_ID = "00E356ED1AD99517003FC87E";
const UITEST_TARGET_NAME = "SwayUITests";
const UITEST_PRODUCT_NAME = "SwayUITests.xctest";

const SCENE_DELEGATE_CLASS_REGEX = /^([ \t]*)class SceneDelegate:\s*ExpoAppSceneDelegate\s*\{/m;

const DEBUG_BUNDLE_URL_REGEX =
    /^([ \t]*)return RCTBundleURLProvider\.sharedSettings\(\)\.jsBundleURL\(forBundleRoot:\s*"\.expo\/\.virtual-metro-entry"\)/m;

const escapeRegExp = (value: string): string => value.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");

const sortLexicographically = (items: string[]): string[] => [...items].sort((a, b) => (a < b ? -1 : a > b ? 1 : 0));

export const patchAppDelegate = (contents: string): string => {
    if (contents.includes(APP_DELEGATE_MARKER)) {
        return contents;
    }

    if (!contents.includes(BUNDLE_URL_ANCHOR)) {
        throw new Error(`patchAppDelegate: expected anchor '${BUNDLE_URL_ANCHOR}' not found`);
    }

    const bundleAnchorIdx = contents.indexOf(BUNDLE_URL_ANCHOR);
    const afterBundleAnchor = contents.slice(bundleAnchorIdx);
    const bundleLineMatch = DEBUG_BUNDLE_URL_REGEX.exec(afterBundleAnchor);
    if (!bundleLineMatch || bundleLineMatch.index === undefined) {
        throw new Error("patchAppDelegate: expected Metro bundleURL return inside bundleURL() not found");
    }

    const bundleIndent = bundleLineMatch[1];
    const embeddedBundleFallback = [
        `${bundleIndent}${APP_DELEGATE_MARKER}`,
        `${bundleIndent}if (ProcessInfo.processInfo.environment["SWAY_UITEST_EMBEDDED_BUNDLE"] == "1" || ProcessInfo.processInfo.environment["SWAY_UITEST_API_URL"] != nil),`,
        `${bundleIndent}  let embeddedBundleURL = Bundle.main.url(forResource: "main", withExtension: "jsbundle")`,
        `${bundleIndent}{`,
        `${bundleIndent}  return embeddedBundleURL`,
        `${bundleIndent}}`,
        `${bundleIndent}return RCTBundleURLProvider.sharedSettings().jsBundleURL(forBundleRoot: ".expo/.virtual-metro-entry")`,
    ].join("\n");

    const matchStart = bundleAnchorIdx + bundleLineMatch.index;
    const matchEnd = matchStart + bundleLineMatch[0].length;
    return contents.slice(0, matchStart) + embeddedBundleFallback + contents.slice(matchEnd);
};

export const patchSceneDelegate = (contents: string): string => {
    if (contents.includes(SCENE_DELEGATE_MARKER)) {
        return contents;
    }

    const classMatch = SCENE_DELEGATE_CLASS_REGEX.exec(contents);
    if (!classMatch || classMatch.index === undefined) {
        throw new Error("patchSceneDelegate: expected anchor 'class SceneDelegate: ExpoAppSceneDelegate {' not found");
    }

    const indent = `${classMatch[1]}  `;
    const launchBridge = [
        classMatch[0],
        `${indent}${SCENE_DELEGATE_MARKER}`,
        "#if DEBUG",
        `${indent}override var initialProperties: [AnyHashable: Any]? {`,
        `${indent}  var uitestEnv: [String: String] = ProcessInfo.processInfo.environment.filter {`,
        `${indent}    $0.key.hasPrefix("SWAY_UITEST_")`,
        `${indent}  }`,
        `${indent}  if uitestEnv.isEmpty {`,
        `${indent}    return nil`,
        `${indent}  }`,
        `${indent}  uitestEnv["SWAY_UITEST_NATIVE_DEBUG"] = "1"`,
        `${indent}  return ["swayUITest": uitestEnv]`,
        `${indent}}`,
        "#endif",
    ].join("\n");

    const matchStart = classMatch.index;
    const matchEnd = matchStart + classMatch[0].length;
    return contents.slice(0, matchStart) + launchBridge + contents.slice(matchEnd);
};

export const patchBundleScriptForUITest = (shellScript: string): string => {
    if (shellScript.includes(BUNDLE_SCRIPT_MARKER)) {
        return shellScript;
    }

    const isPbxQuoted = shellScript.startsWith('"') && shellScript.endsWith('"');
    const inner = isPbxQuoted ? shellScript.slice(1, -1) : shellScript;
    const isEscapedNewline = isPbxQuoted && !inner.includes("\n");
    const nl = isEscapedNewline ? "\\n" : inner.includes("\r\n") ? "\r\n" : "\n";
    const quote = isPbxQuoted ? '\\"' : '"';

    const snippet = [
        BUNDLE_SCRIPT_MARKER,
        `if [[ ${quote}\${SWAY_UITEST_EMBEDDED_BUNDLE:-}${quote} = ${quote}1${quote} ]]; then`,
        "  unset SKIP_BUNDLING",
        "  export CONFIGURATION=Release",
        "fi",
    ].join(nl);

    let patchedInner: string | null = null;
    const skipBundlingPattern = new RegExp(`export SKIP_BUNDLING=1${escapeRegExp(nl)}[ \\t]*fi`);
    const skipMatch = skipBundlingPattern.exec(inner);

    if (skipMatch && skipMatch.index !== undefined) {
        const insertPos = skipMatch.index + skipMatch[0].length;
        patchedInner = inner.slice(0, insertPos) + nl + snippet + inner.slice(insertPos);
    } else {
        const lines = inner.split(nl);
        const rnIndex = lines.findIndex((line) => line.includes("react-native-xcode.sh"));
        const xcodeEnvIndex = lines.findIndex((line) => line.includes(".xcode.env"));
        const targetIndex = rnIndex !== -1 ? rnIndex : xcodeEnvIndex;

        if (targetIndex !== -1) {
            lines.splice(targetIndex, 0, snippet);
            patchedInner = lines.join(nl);
        }
    }

    if (patchedInner === null) {
        throw new Error(
            "patchBundleScriptForUITest: expected SKIP_BUNDLING, .xcode.env, or react-native-xcode.sh anchor not found",
        );
    }

    return isPbxQuoted ? `"${patchedInner}"` : patchedInner;
};

export interface AddUITestsTargetOptions {
    bundleId: string;
    developmentTeam?: string;
    deploymentTarget?: string;
    swiftFiles: string[];
}

const ensureUITestsGroup = (project: XcodeProject, mainGroupUuid: string): string => {
    const existingGroupKey = project.findPBXGroupKey({ name: UITEST_TARGET_NAME });
    if (existingGroupKey) {
        return existingGroupKey;
    }

    const groups = (project.hash.project.objects.PBXGroup ??= {});
    const groupUuid = project.generateUuid();
    groups[groupUuid] = {
        isa: "PBXGroup",
        children: [],
        name: UITEST_TARGET_NAME,
        sourceTree: '"<group>"',
    };
    groups[`${groupUuid}_comment`] = UITEST_TARGET_NAME;
    project.addToPbxGroup(groupUuid, mainGroupUuid);

    return groupUuid;
};

const addSwiftFilesToTarget = (
    project: XcodeProject,
    targetUuid: string,
    groupUuid: string,
    swiftFiles: string[],
): void => {
    const fileRefs = project.pbxFileReferenceSection();
    for (const relPath of sortLexicographically(swiftFiles)) {
        if (project.hasFile(relPath)) {
            continue;
        }
        const added = project.addSourceFile(relPath, { target: targetUuid }, groupUuid);
        if (added && typeof added === "object" && "fileRef" in added) {
            const ref = fileRefs[added.fileRef];
            if (ref && ref.explicitFileType === undefined) {
                delete ref.explicitFileType;
            }
        }
    }
};

const patchSwayBundlePhase = (project: XcodeProject, swayBuildPhases: { value: string }[] | undefined): void => {
    const shellPhases = project.hash.project.objects.PBXShellScriptBuildPhase ?? {};
    for (const phaseRef of swayBuildPhases ?? []) {
        const phase = shellPhases[phaseRef.value];
        if (
            phase &&
            IOSConfig.XcodeUtils.unquote(phase.name) === BUNDLE_PHASE_NAME &&
            typeof phase.shellScript === "string"
        ) {
            phase.shellScript = patchBundleScriptForUITest(phase.shellScript);
        }
    }
};

export const addUITestsTarget = (project: XcodeProject, options: AddUITestsTargetOptions): string => {
    const nativeTargets = IOSConfig.Target.getNativeTargets(project);
    const swayEntry =
        nativeTargets.find(
            ([, target]) =>
                IOSConfig.XcodeUtils.unquote(target.name) === "Sway" &&
                IOSConfig.Target.isTargetOfType(target, IOSConfig.Target.TargetType.APPLICATION),
        ) ??
        nativeTargets.find(([, target]) =>
            IOSConfig.Target.isTargetOfType(target, IOSConfig.Target.TargetType.APPLICATION),
        );

    if (!swayEntry) {
        throw new Error("addUITestsTarget: could not find application target in project.pbxproj");
    }

    const [swayUuid, swayTarget] = swayEntry;
    const swayName = IOSConfig.XcodeUtils.unquote(swayTarget.name);
    const { firstProject } = project.getFirstProject();

    const existingUiTestEntry = nativeTargets.find(
        ([, target]) => IOSConfig.XcodeUtils.unquote(target.name) === UITEST_TARGET_NAME,
    );

    if (existingUiTestEntry) {
        const [existingUuid] = existingUiTestEntry;
        const groupUuid = ensureUITestsGroup(project, firstProject.mainGroup);
        addSwiftFilesToTarget(project, existingUuid, groupUuid, options.swiftFiles);
        patchSwayBundlePhase(project, swayTarget.buildPhases);
        return existingUuid;
    }

    const productFileRefUuid = project.generateUuid();
    const fileRefs = project.pbxFileReferenceSection();
    fileRefs[productFileRefUuid] = {
        isa: "PBXFileReference",
        explicitFileType: '"wrapper.cfbundle"',
        includeInIndex: 0,
        path: `"${UITEST_PRODUCT_NAME}"`,
        sourceTree: "BUILT_PRODUCTS_DIR",
    };
    fileRefs[`${productFileRefUuid}_comment`] = UITEST_PRODUCT_NAME;

    const productsGroup =
        project.pbxGroupByName("Products") ??
        (firstProject.productRefGroup ? project.getPBXGroupByKey(firstProject.productRefGroup) : null);
    if (!productsGroup) {
        throw new Error("addUITestsTarget: could not find Products PBXGroup");
    }
    productsGroup.children.push({
        value: productFileRefUuid,
        comment: UITEST_PRODUCT_NAME,
    });

    const sharedBuildSettings: Record<string, string | number | string[]> = {
        ALWAYS_EMBED_SWIFT_STANDARD_LIBRARIES: "YES",
        CLANG_ENABLE_MODULES: "YES",
        CODE_SIGN_STYLE: "Automatic",
        ...(options.developmentTeam ? { DEVELOPMENT_TEAM: options.developmentTeam } : {}),
        CURRENT_PROJECT_VERSION: 1,
        GENERATE_INFOPLIST_FILE: "YES",
        IPHONEOS_DEPLOYMENT_TARGET: options.deploymentTarget ?? "16.4",
        LD_RUNPATH_SEARCH_PATHS: ['"$(inherited)"', '"@executable_path/Frameworks"', '"@loader_path/Frameworks"'],
        MARKETING_VERSION: "1.0",
        PRODUCT_BUNDLE_IDENTIFIER: `"${options.bundleId}.uitests"`,
        PRODUCT_NAME: '"$(TARGET_NAME)"',
        SWIFT_EMIT_LOC_STRINGS: "NO",
        SWIFT_VERSION: "5.0",
        TARGETED_DEVICE_FAMILY: '"1"',
        TEST_TARGET_NAME: swayName,
        USES_XCTRUNNER: "YES",
    };

    const debugBuildSettings: Record<string, string | number | string[]> = {
        ...sharedBuildSettings,
        ENABLE_TESTABILITY: "YES",
        GCC_PREPROCESSOR_DEFINITIONS: ['"DEBUG=1"', '"$(inherited)"'],
        ONLY_ACTIVE_ARCH: "YES",
        SWIFT_ACTIVE_COMPILATION_CONDITIONS: '"$(inherited) DEBUG"',
        SWIFT_OPTIMIZATION_LEVEL: '"-Onone"',
    };

    const buildConfigListComment = `Build configuration list for PBXNativeTarget "${UITEST_TARGET_NAME}"`;
    const buildConfigList = project.addXCConfigurationList(
        [
            {
                isa: "XCBuildConfiguration",
                name: "Debug",
                buildSettings: debugBuildSettings,
            },
            {
                isa: "XCBuildConfiguration",
                name: "Release",
                buildSettings: { ...sharedBuildSettings },
            },
        ],
        "Release",
        buildConfigListComment,
    );

    const targetUuid = project.generateUuid();
    const target = {
        uuid: targetUuid,
        pbxNativeTarget: {
            isa: "PBXNativeTarget",
            buildConfigurationList: buildConfigList.uuid,
            buildConfigurationList_comment: buildConfigListComment,
            buildPhases: [],
            buildRules: [],
            dependencies: [],
            name: UITEST_TARGET_NAME,
            productName: UITEST_TARGET_NAME,
            productReference: productFileRefUuid,
            productReference_comment: UITEST_PRODUCT_NAME,
            productType: '"com.apple.product-type.bundle.ui-testing"',
        },
    };

    project.addToPbxNativeTargetSection(target);

    const targetsList: { value: string; comment: string }[] = firstProject.targets;
    const swayTargetIndex = targetsList.findIndex((entry) => entry.value === swayUuid);
    if (swayTargetIndex === -1) {
        project.addToPbxProjectSection(target);
    } else {
        targetsList.splice(swayTargetIndex + 1, 0, {
            value: targetUuid,
            comment: UITEST_TARGET_NAME,
        });
    }

    firstProject.attributes ??= {};
    project.addTargetAttribute("TestTargetID", swayUuid, target);

    const objects = project.hash.project.objects;
    objects.PBXTargetDependency ??= {};
    objects.PBXContainerItemProxy ??= {};
    project.addTargetDependency(targetUuid, [swayUuid]);

    project.addBuildPhase([], "PBXSourcesBuildPhase", "Sources", targetUuid);
    project.addBuildPhase([], "PBXFrameworksBuildPhase", "Frameworks", targetUuid);
    project.addBuildPhase([], "PBXResourcesBuildPhase", "Resources", targetUuid);

    const groupUuid = ensureUITestsGroup(project, firstProject.mainGroup);
    addSwiftFilesToTarget(project, targetUuid, groupUuid, options.swiftFiles);
    patchSwayBundlePhase(project, swayTarget.buildPhases);

    return targetUuid;
};

const isRemovableTestableReference = (ref: Record<string, unknown>): boolean => {
    const buildableRefs = ref.BuildableReference;
    if (!Array.isArray(buildableRefs)) {
        return false;
    }

    return buildableRefs.some((entry: unknown) => {
        if (!entry || typeof entry !== "object" || Array.isArray(entry)) {
            return false;
        }
        const attrs = (entry as Record<string, unknown>).$ as Record<string, string> | undefined;
        if (!attrs) {
            return false;
        }
        return (
            attrs.BlueprintIdentifier === STALE_UNIT_TEST_BLUEPRINT_ID ||
            attrs.BuildableName === "SwayTests.xctest" ||
            attrs.BlueprintName === "SwayTests" ||
            attrs.BuildableName === UITEST_PRODUCT_NAME ||
            attrs.BlueprintName === UITEST_TARGET_NAME
        );
    });
};

export const patchSchemeForUITests = async (schemeXml: string, uiTestTargetUuid: string): Promise<string> => {
    const parsed = await XML.parseXMLAsync(schemeXml);
    const scheme = parsed.Scheme as Record<string, unknown> | undefined;
    const testActionList = scheme?.TestAction;
    if (!Array.isArray(testActionList) || !testActionList[0] || typeof testActionList[0] !== "object") {
        throw new Error("patchSchemeForUITests: Scheme is missing TestAction");
    }

    const testAction = testActionList[0] as Record<string, unknown>;
    const testablesList: unknown[] =
        Array.isArray(testAction.Testables) &&
        typeof testAction.Testables[0] === "object" &&
        testAction.Testables[0] !== null
            ? testAction.Testables
            : [{ TestableReference: [] }];
    testAction.Testables = testablesList;

    const testables = testablesList[0] as Record<string, unknown>;
    const existingRefs: unknown[] = Array.isArray(testables.TestableReference) ? testables.TestableReference : [];
    const keptRefs = existingRefs.filter(
        (entry: unknown) =>
            typeof entry === "object" &&
            entry !== null &&
            !Array.isArray(entry) &&
            !isRemovableTestableReference(entry as Record<string, unknown>),
    );

    keptRefs.push({
        $: { skipped: "NO" },
        BuildableReference: [
            {
                $: {
                    BuildableIdentifier: "primary",
                    BlueprintIdentifier: uiTestTargetUuid,
                    BuildableName: UITEST_PRODUCT_NAME,
                    BlueprintName: UITEST_TARGET_NAME,
                    ReferencedContainer: "container:Sway.xcodeproj",
                },
            },
        ],
    });

    testables.TestableReference = keptRefs;

    return `<?xml version="1.0" encoding="UTF-8"?>\n${XML.format(parsed)}\n`;
};

const discoverSwiftFiles = (projectRoot: string, platformProjectRoot: string): string[] => {
    const uiTestsDir = path.join(projectRoot, "ios-uitests");
    if (!fs.existsSync(uiTestsDir)) {
        return [];
    }

    const discovered: string[] = [];
    const walk = (dir: string): void => {
        for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
            const fullPath = path.join(dir, entry.name);
            if (entry.isDirectory()) {
                walk(fullPath);
            } else if (entry.isFile() && entry.name.endsWith(".swift")) {
                discovered.push(path.relative(platformProjectRoot, fullPath).split(path.sep).join("/"));
            }
        }
    };

    walk(uiTestsDir);
    return sortLexicographically(discovered);
};

const resolveDeploymentTarget = (config: ExpoConfig): string | undefined => {
    for (const plugin of config.plugins ?? []) {
        if (Array.isArray(plugin) && plugin[0] === "expo-build-properties") {
            const props = plugin[1] as { ios?: { deploymentTarget?: string } } | undefined;
            if (typeof props?.ios?.deploymentTarget === "string") {
                return props.ios.deploymentTarget;
            }
        }
    }
    return undefined;
};

export const withIosUITests: ConfigPlugin = (config) => {
    let nextConfig = withAppDelegate(config, (modConfig) => {
        if (modConfig.modResults.language !== "swift") {
            throw new Error(`withIosUITests: expected Swift AppDelegate, got ${modConfig.modResults.language}`);
        }
        modConfig.modResults.contents = patchAppDelegate(modConfig.modResults.contents);
        return modConfig;
    });

    nextConfig = withDangerousMod(nextConfig, [
        "ios",
        async (modConfig) => {
            const projectRoot = modConfig.modRequest.projectRoot;
            const projectName = modConfig.modRequest.projectName ?? IOSConfig.XcodeUtils.getProjectName(projectRoot);
            const sceneDelegatePath = path.join(
                modConfig.modRequest.platformProjectRoot,
                projectName,
                "SceneDelegate.swift",
            );
            if (!fs.existsSync(sceneDelegatePath)) {
                throw new Error(`withIosUITests: SceneDelegate.swift not found at ${sceneDelegatePath}`);
            }
            const contents = await fs.promises.readFile(sceneDelegatePath, "utf8");
            await fs.promises.writeFile(sceneDelegatePath, patchSceneDelegate(contents), "utf8");
            return modConfig;
        },
    ]);

    nextConfig = withXcodeProject(nextConfig, (modConfig) => {
        const bundleId = modConfig.ios?.bundleIdentifier ?? config.ios?.bundleIdentifier;
        if (!bundleId) {
            throw new Error("withIosUITests: ios.bundleIdentifier is required");
        }

        const swiftFiles = discoverSwiftFiles(
            modConfig.modRequest.projectRoot,
            modConfig.modRequest.platformProjectRoot,
        );
        addUITestsTarget(modConfig.modResults, {
            bundleId,
            developmentTeam: modConfig.ios?.appleTeamId ?? config.ios?.appleTeamId,
            deploymentTarget: resolveDeploymentTarget(modConfig),
            swiftFiles,
        });
        return modConfig;
    });

    nextConfig = withFinalizedMod(nextConfig, [
        "ios",
        async (modConfig) => {
            const projectRoot = modConfig.modRequest.projectRoot;
            const project = IOSConfig.XcodeUtils.getPbxproj(projectRoot);
            const [uiTestTargetUuid] = IOSConfig.Target.findNativeTargetByName(project, UITEST_TARGET_NAME);

            const schemePaths = IOSConfig.Paths.findSchemePaths(projectRoot);
            const projectName = modConfig.modRequest.projectName ?? IOSConfig.XcodeUtils.getProjectName(projectRoot);
            const expectedSchemeFile = `${projectName.toLowerCase()}.xcscheme`;
            const schemePath =
                schemePaths.find((candidate) => path.basename(candidate).toLowerCase() === expectedSchemeFile) ??
                schemePaths[0];

            if (!schemePath) {
                throw new Error(`withIosUITests: could not locate .xcscheme under ${projectRoot}/ios`);
            }

            const schemeXml = await fs.promises.readFile(schemePath, "utf8");
            const patchedXml = await patchSchemeForUITests(schemeXml, uiTestTargetUuid);
            await fs.promises.writeFile(schemePath, patchedXml, "utf8");

            return modConfig;
        },
    ]);

    return nextConfig;
};
