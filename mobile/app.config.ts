import { ExpoConfig, ConfigContext } from "expo/config";
import * as fs from "fs";
import * as path from "path";

import {
    AndroidConfig,
    ConfigPlugin,
    withDangerousMod,
    withGradleProperties,
    withPodfile,
    withStringsXml,
} from "expo/config-plugins";

// @lat: [[mobile-app-config-ts-import-extension#Why the list is not simply copied into the config]]
import { DEEP_LINK_PATTERNS, androidPathData } from "./src/navigation/deepLinkPatterns.ts";
import { withIosUITests } from "./plugins/withIosUITests.ts";

// Plugin to set kotlin.jvm.target.validation.mode=warning in android/gradle.properties
// Prevents Gradle failure when libraries (like react-native-passkey) declare Java 1.8 compatibility
// while the root Kotlin compiler runs against JVM target 17/21.
const withKotlinTargetValidationWarning: ConfigPlugin = (config) => {
    return withGradleProperties(config, (modConfig) => {
        modConfig.modResults = AndroidConfig.BuildProperties.updateAndroidBuildProperty(
            modConfig.modResults,
            "kotlin.jvm.target.validation.mode",
            "warning",
        );
        return modConfig;
    });
};

// @lat: [[mobile-expo-config#The home-screen name is set apart from the Expo name]]
export const APP_DISPLAY_NAME = "sway.vote";

export const withAndroidDisplayName: ConfigPlugin = (config) =>
    withStringsXml(config, (modConfig) => {
        modConfig.modResults = AndroidConfig.Strings.setStringItem(
            [AndroidConfig.Resources.buildResourceItem({ name: "app_name", value: APP_DISPLAY_NAME })],
            modConfig.modResults,
        );
        return modConfig;
    });

const EMULATOR_NETWORK_CONFIG = "sway_emulator_network_security";
const EMULATOR_RELEASE_MANIFEST = `<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application android:networkSecurityConfig="@xml/${EMULATOR_NETWORK_CONFIG}" />
</manifest>
`;
const EMULATOR_NETWORK_POLICY = `<network-security-config>
    <base-config cleartextTrafficPermitted="false" />
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">10.0.2.2</domain>
    </domain-config>
</network-security-config>
`;

// @lat: [[mobile-sentry-init-design#How Android emulator release builds reach the collector]]
export const withAndroidEmulatorReleaseNetwork: ConfigPlugin = (config) => {
    const enabled = process.env.SWAY_ANDROID_EMULATOR_RELEASE === "1" && !process.env.EAS_BUILD;
    return withDangerousMod(config, [
        "android",
        (modConfig) => {
            const releaseDir = path.join(modConfig.modRequest.platformProjectRoot, "app", "src", "release");
            const manifestPath = path.join(releaseDir, "AndroidManifest.xml");
            const policyPath = path.join(releaseDir, "res", "xml", `${EMULATOR_NETWORK_CONFIG}.xml`);
            const existingManifest = fs.existsSync(manifestPath) ? fs.readFileSync(manifestPath, "utf8") : undefined;
            const existingPolicy = fs.existsSync(policyPath) ? fs.readFileSync(policyPath, "utf8") : undefined;

            if (enabled) {
                if (existingManifest !== undefined && existingManifest !== EMULATOR_RELEASE_MANIFEST) {
                    throw new Error(`Android emulator release policy would overwrite ${manifestPath}`);
                }
                if (existingPolicy !== undefined && existingPolicy !== EMULATOR_NETWORK_POLICY) {
                    throw new Error(`Android emulator release policy would overwrite ${policyPath}`);
                }
                fs.mkdirSync(path.dirname(policyPath), { recursive: true });
                fs.writeFileSync(policyPath, EMULATOR_NETWORK_POLICY);
                fs.writeFileSync(manifestPath, EMULATOR_RELEASE_MANIFEST);
            } else {
                if (existingManifest === EMULATOR_RELEASE_MANIFEST) fs.rmSync(manifestPath);
                if (existingPolicy === EMULATOR_NETWORK_POLICY) fs.rmSync(policyPath);
            }
            return modConfig;
        },
    ]);
};

const POD_TARGET_FLOOR_MARKER = "# sway: pod deployment target floor";
const POST_INSTALL_HOOK = "post_install do |installer|\n";

// @lat: [[mobile-expo-config#Why every Pods target gets the iOS floor]]
export const addPodDeploymentTargetFloor = (podfile: string): string => {
    if (podfile.includes(POD_TARGET_FLOOR_MARKER)) return podfile;
    if (!podfile.includes(POST_INSTALL_HOOK)) {
        throw new Error("addPodDeploymentTargetFloor: the Podfile has no post_install hook");
    }

    const floor = [
        `    ${POD_TARGET_FLOOR_MARKER}`,
        "    floor = podfile_properties['ios.deploymentTarget'] || '16.4'",
        "    installer.pods_project.targets.each do |target|",
        "      target.build_configurations.each do |build_config|",
        "        current = build_config.build_settings['IPHONEOS_DEPLOYMENT_TARGET']",
        "        if current.nil? || Gem::Version.new(current) < Gem::Version.new(floor)",
        "          build_config.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = floor",
        "        end",
        "      end",
        "    end",
        "",
    ].join("\n");

    return podfile.replace(POST_INSTALL_HOOK, `${POST_INSTALL_HOOK}${floor}`);
};

export const withPodDeploymentTargetFloor: ConfigPlugin = (config) =>
    withPodfile(config, (modConfig) => {
        modConfig.modResults.contents = addPodDeploymentTargetFloor(modConfig.modResults.contents);
        return modConfig;
    });

// Single source of truth for dynamic + static Expo config (per Task 0 single-config consolidation).
// app.json is intentionally a stub holding only name + slug; everything else is set here so the
// build matrix (bundle id, team id, AASA, intent filters, plugins, extras) is unified.

// Resolve a Firebase services file only when it actually exists. Without this guard, Expo's
// withGoogleServicesFile mod tries to copyFileSync a phantom path and prebuild --clean fails.
// Direct APNs (via apnotic) is the default push transport, so these files are optional in dev.
const resolveGoogleServicesFile = (envVar: string, defaultPath: string): string | undefined => {
    const candidate = process.env[envVar] ?? defaultPath;
    const absolute = path.isAbsolute(candidate) ? candidate : path.join(__dirname, candidate);
    return fs.existsSync(absolute) ? candidate : undefined;
};

// @lat: [[mobile-sentry-init-design#Why the DSN is trimmed at config time]]
const resolveSentryDsn = (): string | undefined => process.env.SENTRY_DSN_MOBILE?.trim() || undefined;

// @lat: [[android-app-links]]
const androidLinkData = (host: string) =>
    DEEP_LINK_PATTERNS.map((pattern) => ({
        scheme: "https",
        host,
        ...androidPathData(pattern),
    }));

// @lat: [[mobile-expo-config#Deployment identifiers come from the environment]]
const appleTeamId = process.env.APPLE_TEAM_ID || undefined;
const expoOwner = process.env.EXPO_OWNER || undefined;
const easProjectId = process.env.EAS_PROJECT_ID || undefined;

// @lat: [[mobile-expo-config#Deployment identifiers come from the environment#Why a missing bundle id stops the config]]
const requireBundleId = (): string => {
    const bundleId = process.env.APPLE_BUNDLE_ID;
    if (bundleId) return bundleId;

    throw new Error(
        "APPLE_BUNDLE_ID is unset. Export it, or run through mobile/scripts/with-vault-env.sh, which reads it from mobile/.env.local or else the secret-store item SWAY_BUNDLE_ID.",
    );
};

// @lat: [[mobile-expo-config#Deployment identifiers come from the environment#The dev tunnel host is claimed only when set]]
const devTunnelDomains = (host: string | undefined): string[] =>
    host ? [`webcredentials:${host}?mode=developer`, `applinks:${host}?mode=developer`] : [];

const resolveConfig = ({ config }: ConfigContext): ExpoConfig => {
    const bundleId = requireBundleId();
    const devTunnelHost = process.env.EXPO_PUBLIC_DEV_TUNNEL_HOST || undefined;
    // Sentry's Expo plugin injects a native build phase that runs `sentry-cli` to upload
    // source maps. That step requires SENTRY_AUTH_TOKEN and fails the build when absent.
    const enableSentry = Boolean(process.env.SENTRY_AUTH_TOKEN);
    const sentryOrg = process.env.SENTRY_ORG?.trim() || undefined;
    const sentryProject = process.env.SENTRY_PROJECT?.trim() || undefined;

    return withKotlinTargetValidationWarning({
        ...(config as ExpoConfig),
        ...(expoOwner ? { owner: expoOwner } : {}),
        name: config.name ?? "Sway",
        slug: config.slug ?? "sway-mobile",
        version: "1.0.0",
        orientation: "portrait",
        userInterfaceStyle: "automatic",
        scheme: "sway",
        icon: "./assets/icon.png",
        ios: {
            // @lat: [[mobile-expo-config#Why each platform block extends the static config]]
            ...(config.ios ?? {}),
            bundleIdentifier: bundleId,
            ...(appleTeamId ? { appleTeamId } : {}),
            associatedDomains: [
                "webcredentials:app.sway.vote",
                "applinks:sway.vote",
                // @lat: [[mobile-expo-config#Deployment identifiers come from the environment#Links are claimed on both Sway hosts]]
                "applinks:app.sway.vote",
                ...devTunnelDomains(devTunnelHost),
            ],
            supportsTablet: false,
            // @lat: [[local-store-uploads#Why export compliance is declared in the config]]
            infoPlist: {
                ITSAppUsesNonExemptEncryption: false,
                CFBundleDisplayName: APP_DISPLAY_NAME,
            },
            // Phase 32 Plan 11 (H2 — optional): GoogleService-Info.plist registers
            // iOS through FCM's APNs-bridge if present. The default backend strategy
            // is direct APNs via apnotic (see app/services/apns_client.rb), so this
            // file is only required if iOS push is routed through Firebase. Loaded
            // from env so CI/EAS can inject the path without committing the file.
            googleServicesFile: resolveGoogleServicesFile("GOOGLE_SERVICE_INFO_PLIST", "./GoogleService-Info.plist"),
        },
        android: {
            // @lat: [[mobile-expo-config#Why each platform block extends the static config]]
            ...(config.android ?? {}),
            package: bundleId,
            adaptiveIcon: {
                foregroundImage: "./assets/adaptive-icon.png",
            },
            // Phase 32 Plan 11 (H2): google-services.json so Expo wires the native
            // FCM client; getDevicePushTokenAsync() then returns a NATIVE FCM
            // registration token (not an ExponentPushToken). Loaded from env so
            // CI can inject the file path without committing it to the repo.
            googleServicesFile: resolveGoogleServicesFile("GOOGLE_SERVICES_JSON", "./google-services.json"),
            intentFilters: [
                {
                    action: "VIEW",
                    autoVerify: true,
                    data: androidLinkData("sway.vote"),
                    category: ["BROWSABLE", "DEFAULT"],
                },
                {
                    action: "VIEW",
                    autoVerify: true,
                    data: androidLinkData("app.sway.vote"),
                    category: ["BROWSABLE", "DEFAULT"],
                },
                // Dev tunnel parity with iOS associatedDomains. autoVerify still requires
                // ANDROID_CERT_SHA256_FINGERPRINTS to be set so /.well-known/assetlinks.json
                // returns a populated array on the dev host — until then, links open via
                // disambiguation chooser (still functional, just not auto-opened).
                ...(devTunnelHost
                    ? [
                          {
                              action: "VIEW",
                              autoVerify: true,
                              data: androidLinkData(devTunnelHost),
                              category: ["BROWSABLE", "DEFAULT"],
                          },
                      ]
                    : []),
            ],
        },
        plugins: [
            "expo-font",
            ["expo-notifications", { icon: "./assets/notification-icon.png" }],
            "expo-secure-store",
            "expo-sqlite",
            "expo-web-browser",
            // App-store launch screen. backgroundColor mirrors the flat Sway
            // --background token: #f7f9fc (light) / #212529 (dark). Keeps the
            // cold-start splash aligned with the app shell so there's no cream
            // flash before the React tree renders.
            [
                "expo-splash-screen",
                {
                    image: "./assets/splash-icon.png",
                    imageWidth: 240,
                    resizeMode: "contain",
                    backgroundColor: "#f7f9fc",
                    dark: {
                        image: "./assets/splash-icon.png",
                        backgroundColor: "#212529",
                    },
                },
            ],
            ...(enableSentry
                ? [
                      [
                          "@sentry/react-native/expo",
                          {
                              ...(sentryOrg ? { organization: sentryOrg } : {}),
                              ...(sentryProject ? { project: sentryProject } : {}),
                          },
                      ] as [string, { organization?: string; project?: string }],
                  ]
                : []),
            // iOS 15+ matches react-native-passkey's floor and silences the
            // Sentry deployment-target warning (Sentry SDK requires >= 12).
            // Android Credential Manager / native passkey requires API 28+
            // (react-native-passkey throws PasskeyNotSupported below this).
            [
                "expo-build-properties",
                {
                    ios: { deploymentTarget: "16.4" },
                    android: { minSdkVersion: 28 },
                },
            ],
        ],
        extra: {
            ...config.extra,
            ...(easProjectId ? { eas: { projectId: easProjectId } } : {}),
            apiBaseUrl: process.env.EXPO_PUBLIC_API_URL || "https://app.sway.vote",
            webauthnRpId: "app.sway.vote",
            sentryDsn: resolveSentryDsn(),
            // Where development errors go: the collector on the machine running the
            // dev server, never Sentry. mise.toml exports this from
            // config/rustrak_project.key, which bin/rustrak-provision writes. Absent
            // means errors stay in the console, which breaks nothing.
            rustrakDsn: process.env.RUSTRAK_DSN_MOBILE,
            // Google Places API key (Places API New). The key is restricted in
            // Google Cloud to the app's bundle id, so requests must include
            // X-Ios-Bundle-Identifier. Android requires a separate key (not yet
            // issued); AddressAutocomplete falls back to manual entry when the
            // key is missing for the current platform.
            googlePlacesApiKeyIOS: process.env.EXPO_PUBLIC_GOOGLE_PLACES_API_KEY_IOS,
            googlePlacesApiKeyAndroid: process.env.EXPO_PUBLIC_GOOGLE_PLACES_API_KEY_ANDROID,
        },
    });
};

export default (context: ConfigContext): ExpoConfig =>
    withIosUITests(
        withAndroidEmulatorReleaseNetwork(withAndroidDisplayName(withPodDeploymentTargetFloor(resolveConfig(context)))),
    );
