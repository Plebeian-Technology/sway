import * as fs from "fs";
import * as os from "os";
import * as path from "path";

import { compileModsAsync, XML } from "expo/config-plugins";

import appConfig, {
    addPodDeploymentTargetFloor,
    APP_DISPLAY_NAME,
    withAndroidDisplayName,
    withAndroidEmulatorReleaseNetwork,
} from "../app.config";
import { DEEP_LINK_PATTERNS } from "../src/navigation/deepLinkPatterns.ts";

const build = () => appConfig({ config: { name: "Sway", slug: "sway-mobile" } } as never);

const stubbedEnv = {
    APPLE_BUNDLE_ID: "app.example.test",
    EXPO_PUBLIC_DEV_TUNNEL_HOST: "tunnel.example.test",
    SENTRY_DSN_MOBILE: "https://key@o1.ingest.us.sentry.io/1\n",
    SWAY_ANDROID_EMULATOR_RELEASE: "",
    EAS_BUILD: "",
};

const originalEnv = Object.fromEntries(Object.keys(stubbedEnv).map((name) => [name, process.env[name]]));

describe("app.config.ts", () => {
    beforeEach(() => {
        Object.assign(process.env, stubbedEnv);
    });

    afterEach(() => {
        Object.entries(originalEnv).forEach(([name, value]) => {
            if (value === undefined) delete process.env[name];
            else process.env[name] = value;
        });
    });

    it("takes both platforms' app identifier from APPLE_BUNDLE_ID", () => {
        const config = build();

        expect(config.ios?.bundleIdentifier).toBe("app.example.test");
        expect(config.android?.package).toBe("app.example.test");
    });

    // @lat: [[mobile-expo-config#Deployment identifiers come from the environment#Why a missing bundle id stops the config]]
    it("refuses to resolve without APPLE_BUNDLE_ID, naming the variable and the runner", () => {
        delete process.env.APPLE_BUNDLE_ID;

        expect(build).toThrow(/APPLE_BUNDLE_ID.*with-vault-env\.sh/);
    });

    // @lat: [[mobile-expo-config#Deployment identifiers come from the environment#The dev tunnel host is claimed only when set]]
    it("claims the dev tunnel host only when one is set", () => {
        expect(build().ios?.associatedDomains).toEqual([
            "webcredentials:app.sway.vote",
            "applinks:sway.vote",
            "applinks:app.sway.vote",
            "webcredentials:tunnel.example.test?mode=developer",
            "applinks:tunnel.example.test?mode=developer",
        ]);
        expect(build().android?.intentFilters).toHaveLength(3);

        delete process.env.EXPO_PUBLIC_DEV_TUNNEL_HOST;

        expect(build().ios?.associatedDomains).toEqual([
            "webcredentials:app.sway.vote",
            "applinks:sway.vote",
            "applinks:app.sway.vote",
        ]);
        expect(build().android?.intentFilters?.map((filter) => filter.data)).toEqual([
            expect.arrayContaining([expect.objectContaining({ host: "sway.vote" })]),
            expect.arrayContaining([expect.objectContaining({ host: "app.sway.vote" })]),
        ]);
    });

    // @lat: [[mobile-expo-config#Deployment identifiers come from the environment#Links are claimed on both Sway hosts]]
    it("claims every link pattern on app.sway.vote as well as sway.vote", () => {
        const hostsOf = (filter: { data?: unknown }) => (filter.data as { host: string }[]).map((entry) => entry.host);
        const appHostFilter = build().android?.intentFilters?.find((filter) =>
            hostsOf(filter).includes("app.sway.vote"),
        );

        expect(appHostFilter?.autoVerify).toBe(true);
        expect(new Set(hostsOf(appHostFilter!))).toEqual(new Set(["app.sway.vote"]));
        expect(appHostFilter?.data).toHaveLength(DEEP_LINK_PATTERNS.length);
    });

    // @lat: [[mobile-sentry-init-design#Why the DSN is trimmed at config time]]
    it("strips whitespace from the Sentry DSN and leaves it absent when blank", () => {
        expect(build().extra?.sentryDsn).toBe("https://key@o1.ingest.us.sentry.io/1");

        process.env.SENTRY_DSN_MOBILE = " \n";

        expect(build().extra?.sentryDsn).toBeUndefined();
    });

    it("passes trimmed SENTRY_ORG and SENTRY_PROJECT to the Sentry Expo plugin when SENTRY_AUTH_TOKEN is set", () => {
        const saved = {
            SENTRY_AUTH_TOKEN: process.env.SENTRY_AUTH_TOKEN,
            SENTRY_ORG: process.env.SENTRY_ORG,
            SENTRY_PROJECT: process.env.SENTRY_PROJECT,
        };
        try {
            process.env.SENTRY_AUTH_TOKEN = "token-123";
            process.env.SENTRY_ORG = " sway-org \n";
            process.env.SENTRY_PROJECT = " sway-rn \n";

            expect(build().plugins).toContainEqual([
                "@sentry/react-native/expo",
                { organization: "sway-org", project: "sway-rn" },
            ]);
        } finally {
            Object.entries(saved).forEach(([name, value]) => {
                if (value === undefined) delete process.env[name];
                else process.env[name] = value;
            });
        }
    });

    // @lat: [[mobile-expo-config#New Architecture is not a config key on Expo 55]]
    it("sets no newArchEnabled key", () => {
        expect(Object.keys(build())).not.toContain("newArchEnabled");
    });

    it("derives both platforms' deep links from one list", () => {
        const config = build();

        expect(config.ios?.associatedDomains).toHaveLength(5);
        config.android?.intentFilters?.forEach((filter) => {
            expect(filter.data).toHaveLength(DEEP_LINK_PATTERNS.length);
        });
    });

    // @lat: [[mobile-expo-config#The home-screen name is set apart from the Expo name]]
    it("shows sway.vote under the iOS icon while the Expo name stays Sway", () => {
        const config = build();

        expect(APP_DISPLAY_NAME).toBe("sway.vote");
        expect(config.name).toBe("Sway");
        expect(config.ios?.infoPlist?.CFBundleDisplayName).toBe(APP_DISPLAY_NAME);
    });

    it("shows sway.vote under the Android launcher icon", async () => {
        const root = fs.mkdtempSync(path.join(os.tmpdir(), "sway-android-name-"));
        const valuesDir = path.join(root, "android", "app", "src", "main", "res", "values");
        fs.mkdirSync(valuesDir, { recursive: true });
        fs.writeFileSync(
            path.join(valuesDir, "strings.xml"),
            '<resources>\n  <string name="app_name">Sway</string>\n</resources>\n',
            "utf8",
        );

        try {
            const compiled = await compileModsAsync(withAndroidDisplayName({ name: "Sway", slug: "sway-mobile" }), {
                projectRoot: root,
                platforms: ["android"],
                introspect: true,
            });
            const strings = compiled._internal?.modResults?.android?.strings;

            expect(strings?.resources?.string).toContainEqual({ $: { name: "app_name" }, _: APP_DISPLAY_NAME });
        } finally {
            fs.rmSync(root, { recursive: true, force: true });
        }
    });

    // @lat: [[mobile-sentry-init-design#How Android emulator release builds reach the collector]]
    it("limits Android release cleartext to the emulator host during opt-in local prebuilds", async () => {
        const root = fs.mkdtempSync(path.join(os.tmpdir(), "sway-android-emulator-release-"));
        const releaseDir = path.join(root, "android", "app", "src", "release");
        const manifestPath = path.join(releaseDir, "AndroidManifest.xml");
        const policyPath = path.join(releaseDir, "res", "xml", "sway_emulator_network_security.xml");
        const prebuild = () =>
            compileModsAsync(withAndroidEmulatorReleaseNetwork({ name: "Sway", slug: "sway-mobile" }), {
                projectRoot: root,
                platforms: ["android"],
            });

        try {
            process.env.SWAY_ANDROID_EMULATOR_RELEASE = "1";
            await prebuild();
            expect(fs.readFileSync(manifestPath, "utf8")).toContain(
                'android:networkSecurityConfig="@xml/sway_emulator_network_security"',
            );
            expect(await XML.parseXMLAsync(fs.readFileSync(policyPath, "utf8"))).toEqual({
                "network-security-config": {
                    "base-config": [{ $: { cleartextTrafficPermitted: "false" } }],
                    "domain-config": [
                        {
                            $: { cleartextTrafficPermitted: "true" },
                            domain: [{ $: { includeSubdomains: "false" }, _: "10.0.2.2" }],
                        },
                    ],
                },
            });

            delete process.env.SWAY_ANDROID_EMULATOR_RELEASE;
            await prebuild();
            expect(fs.existsSync(manifestPath)).toBe(false);
            expect(fs.existsSync(policyPath)).toBe(false);

            process.env.SWAY_ANDROID_EMULATOR_RELEASE = "1";
            process.env.EAS_BUILD = "true";
            await prebuild();
            expect(fs.existsSync(manifestPath)).toBe(false);
            expect(fs.existsSync(policyPath)).toBe(false);
        } finally {
            fs.rmSync(root, { recursive: true, force: true });
        }
    });

    // @lat: [[mobile-expo-config#Why every Pods target gets the iOS floor]]
    it("raises every Pods target, resource bundles included, to the app's iOS floor", () => {
        const podfile = [
            "target 'Sway' do",
            "  post_install do |installer|",
            "    react_native_post_install(installer)",
            "  end",
            "end",
            "",
        ].join("\n");

        const patched = addPodDeploymentTargetFloor(podfile);

        expect(patched).toContain("installer.pods_project.targets.each do |target|");
        expect(patched).toContain("podfile_properties['ios.deploymentTarget']");
        expect(patched.indexOf("pods_project.targets")).toBeLessThan(patched.indexOf("react_native_post_install"));
        expect(addPodDeploymentTargetFloor(patched)).toBe(patched);
        expect(() => addPodDeploymentTargetFloor("target 'Sway' do\nend\n")).toThrow(/post_install/);
        const { mods } = build() as { mods?: { ios?: { podfile?: unknown } } };
        expect(mods?.ios?.podfile).toEqual(expect.any(Function));
    });
});
