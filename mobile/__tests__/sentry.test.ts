// @lat: [[mobile-test-infrastructure-notes#sentry.test.ts: mocking expo-constants and importing initSentry once]]
jest.mock("expo-constants", () => ({ __esModule: true, default: { expoConfig: { extra: {} } } }));

let mockIsDevice = true;
jest.mock("expo-device", () => ({
    get isDevice() {
        return mockIsDevice;
    },
}));

import * as Sentry from "@sentry/react-native";
import Constants from "expo-constants";
import { Platform } from "react-native";

import { initSentry } from "../src/observability/sentry";

test.each([
    ["ios", true],
    ["ios", false],
    ["android", true],
    ["android", false],
] as const)("uses only local Rustrak on virtual %s devices with __DEV__ set to %s", (platform, dev) => {
    const restorePlatform = jest.replaceProperty(Platform, "OS", platform).restore;
    const devGlobal = globalThis as { __DEV__?: boolean };
    const originalDev = devGlobal.__DEV__;
    const config = Constants.expoConfig as { extra: Record<string, unknown> };
    const originalExtra = config.extra;
    mockIsDevice = false;
    devGlobal.__DEV__ = dev;
    config.extra = {
        rustrakDsn: "http://abc123@localhost:8482/1",
        sentryDsn: "https://key@o1.ingest.sentry.io/1",
    };
    (Sentry.init as jest.Mock).mockClear();
    try {
        initSentry();

        expect(Sentry.init).toHaveBeenCalledTimes(1);
        expect(Sentry.init).toHaveBeenCalledWith(
            expect.objectContaining({
                dsn: platform === "android" ? "http://abc123@10.0.2.2:8482/1" : "http://abc123@localhost:8482/1",
                debug: dev,
                environment: "development",
                tracesSampleRate: 0,
                sendDefaultPii: false,
                beforeSend: expect.any(Function),
            }),
        );
    } finally {
        restorePlatform();
        mockIsDevice = true;
        devGlobal.__DEV__ = originalDev;
        config.extra = originalExtra;
    }
});

// @lat: [[mobile-test-infrastructure-notes#sentry.test.ts: mocking expo-constants and importing initSentry once]]
describe("initSentry in development", () => {
    const setExtra = (extra: Record<string, unknown>) => {
        (Constants.expoConfig as { extra: Record<string, unknown> }).extra = extra;
    };

    beforeEach(() => {
        (Sentry.init as jest.Mock).mockClear();
        setExtra({});
    });

    it("does not initialize when no collector address is set", () => {
        initSentry();

        expect(Sentry.init).not.toHaveBeenCalled();
    });

    it("initializes against a collector on the dev machine", () => {
        setExtra({ rustrakDsn: "http://abc123@localhost:8482/1" });

        initSentry();

        expect(Sentry.init).toHaveBeenCalledWith(expect.objectContaining({ dsn: "http://abc123@localhost:8482/1" }));
    });

    // @lat: [[local-error-reporting-design#Why SwayLocalErrorDsn refuses rather than warns]]
    it("refuses an address that is not on the dev machine", () => {
        setExtra({ rustrakDsn: "http://abc123@errors.example.com/1" });

        initSentry();

        expect(Sentry.init).not.toHaveBeenCalled();
    });

    it("never falls back to the production Sentry address in development", () => {
        setExtra({ sentryDsn: "https://key@o1.ingest.sentry.io/1" });

        initSentry();

        expect(Sentry.init).not.toHaveBeenCalled();
    });

    it("asks for no tracing, which the collector discards anyway", () => {
        setExtra({ rustrakDsn: "http://abc123@localhost:8482/1" });

        initSentry();

        expect(Sentry.init).toHaveBeenCalledWith(expect.objectContaining({ tracesSampleRate: 0 }));
    });

    it("scrubs an event through beforeSend", () => {
        setExtra({ rustrakDsn: "http://abc123@localhost:8482/1" });

        initSentry();

        const { beforeSend } = (Sentry.init as jest.Mock).mock.calls[0][0];
        const scrubbed = beforeSend({ message: "reach planted.person@example-not-real.org" });

        expect(scrubbed.message).toBe("reach [FILTERED_EMAIL]");
    });
});

describe("initSentry in production", () => {
    const devGlobal = globalThis as { __DEV__?: boolean };
    let originalDev: boolean | undefined;

    const setExtra = (extra: Record<string, unknown>) => {
        (Constants.expoConfig as { extra: Record<string, unknown> }).extra = extra;
    };

    beforeEach(() => {
        originalDev = devGlobal.__DEV__;
        devGlobal.__DEV__ = false;
        (Sentry.init as jest.Mock).mockClear();
        setExtra({});
    });

    afterEach(() => {
        devGlobal.__DEV__ = originalDev;
        mockIsDevice = true;
    });

    it.each([undefined, "http://abc123@errors.example.com/1", "http://abc123@10.0.2.2:8482/1"])(
        "never falls back to hosted Sentry on an iOS simulator with collector %s",
        (rustrakDsn) => {
            mockIsDevice = false;
            setExtra({ rustrakDsn, sentryDsn: "https://key@o1.ingest.sentry.io/1" });

            initSentry();

            expect(Sentry.init).not.toHaveBeenCalled();
        },
    );

    it("passes sendDefaultPii: false and a beforeSend callback that scrubs sensitive fields via scrubErrorEvent", () => {
        setExtra({ sentryDsn: "https://key@o1.ingest.sentry.io/1" });

        initSentry();

        expect(Sentry.init).toHaveBeenCalledWith(
            expect.objectContaining({
                dsn: "https://key@o1.ingest.sentry.io/1",
                sendDefaultPii: false,
                beforeSend: expect.any(Function),
            }),
        );

        const { beforeSend } = (Sentry.init as jest.Mock).mock.calls[0][0];
        const scrubbed = beforeSend({
            message: "Error for voter@example.org",
            extra: {
                bearer_token: "secret-token",
                street: "100 Holliday St",
            },
        });

        expect(scrubbed.message).toBe("Error for [FILTERED_EMAIL]");
        expect(scrubbed.extra).toEqual({
            bearer_token: "[FILTERED]",
            street: "[FILTERED]",
        });
    });
});
