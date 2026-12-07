import React from "react";
import { LogBox, Share } from "react-native";
import * as SecureStore from "expo-secure-store";
import { createConsumer } from "@rails/actioncable";
import { act, render, renderHook, screen, waitFor } from "@testing-library/react-native";

jest.mock("expo-splash-screen", () => ({
    preventAutoHideAsync: jest.fn(async () => true),
    hideAsync: jest.fn(async () => {}),
}));

jest.mock("../src/navigation/RootNavigator", () => {
    const ReactMod = require("react");
    const { View: RNView } = require("react-native");
    return function MockRootNavigator() {
        return ReactMod.createElement(RNView, { testID: "root-navigator" });
    };
});

import App from "../App";
import { apiClient } from "../src/api/client";
import { sessionStore } from "../src/auth/sessionStore";
import { tokenStore } from "../src/auth/tokenStore";
import { bootstrapCache } from "../src/cache/bootstrapCache";
import * as cacheDb from "../src/cache/db";
import { PREFS_KEYS, prefsCache } from "../src/cache/prefsCache";
import * as consumerModule from "../src/channels/consumer";
import { API_BASE_URL, getApiBaseUrl, setApiBaseUrlOverride } from "../src/constants/api";
import * as useBillsModule from "../src/hooks/useBills";
import { useReachability } from "../src/hooks/useReachability";
import { useShareBill } from "../src/hooks/useShareBill";
import { localeOverride } from "../src/state/localeOverride";
import {
    applySyncUITestConfig,
    hasUITestLaunchConfig,
    isUITestLaunchAllowed,
    prepareUITestLaunch,
    type SwayUITestLaunchProps,
} from "../src/utils/uiTestLaunch";

const originalFetch = global.fetch;

function withDev(value: boolean, fn: () => void | Promise<void>): void | Promise<void> {
    const g = globalThis as { __DEV__?: boolean };
    const prev = g.__DEV__;
    g.__DEV__ = value;
    const restore = () => {
        g.__DEV__ = prev;
    };
    try {
        const result = fn();
        if (result && typeof (result as Promise<void>).then === "function") {
            return (result as Promise<void>).finally(restore);
        }
        restore();
        return undefined;
    } catch (e) {
        restore();
        throw e;
    }
}

describe("uiTestLaunch", () => {
    let secureData: Map<string, string>;
    let ignoreAllLogsSpy: jest.SpyInstance;

    beforeEach(() => {
        jest.clearAllMocks();
        secureData = new Map<string, string>();
        (SecureStore.getItemAsync as jest.Mock).mockImplementation(async (key: string) => secureData.get(key) ?? null);
        (SecureStore.setItemAsync as jest.Mock).mockImplementation(async (key: string, value: string) => {
            secureData.set(key, value);
        });
        (SecureStore.deleteItemAsync as jest.Mock).mockImplementation(async (key: string) => {
            secureData.delete(key);
        });
        ignoreAllLogsSpy = jest.spyOn(LogBox, "ignoreAllLogs").mockImplementation(() => {});
        global.fetch = jest.fn() as unknown as typeof fetch;
    });

    afterEach(() => {
        setApiBaseUrlOverride(null);
        consumerModule.destroyConsumer();
        localeOverride.clear();
        useBillsModule.clearCapturedCategories();
        ignoreAllLogsSpy.mockRestore();
        jest.restoreAllMocks();
        global.fetch = originalFetch;
    });

    describe("constants/api runtime override", () => {
        it("returns API_BASE_URL by default", () => {
            expect(getApiBaseUrl()).toBe(API_BASE_URL);
        });

        it("sets and trims trailing slashes on the override URL in __DEV__", () => {
            setApiBaseUrlOverride("http://127.0.0.1:4567");
            expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");

            setApiBaseUrlOverride("http://127.0.0.1:4567///");
            expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
        });

        it("resets back to API_BASE_URL when passed null or empty string", () => {
            setApiBaseUrlOverride("http://127.0.0.1:4567");
            expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");

            setApiBaseUrlOverride(null);
            expect(getApiBaseUrl()).toBe(API_BASE_URL);

            setApiBaseUrlOverride("http://127.0.0.1:4567");
            setApiBaseUrlOverride("");
            expect(getApiBaseUrl()).toBe(API_BASE_URL);
        });

        it("is a no-op when __DEV__ is false and allowEmbeddedDebug is not true", () => {
            withDev(false, () => {
                setApiBaseUrlOverride("http://127.0.0.1:4567");
                expect(getApiBaseUrl()).toBe(API_BASE_URL);

                setApiBaseUrlOverride("http://127.0.0.1:4567", { allowEmbeddedDebug: false });
                expect(getApiBaseUrl()).toBe(API_BASE_URL);
            });
        });

        it("allows setting and clearing the override when __DEV__ is false and allowEmbeddedDebug is true", () => {
            withDev(false, () => {
                setApiBaseUrlOverride("http://127.0.0.1:4567///", { allowEmbeddedDebug: true });
                expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");

                setApiBaseUrlOverride(null, { allowEmbeddedDebug: true });
                expect(getApiBaseUrl()).toBe(API_BASE_URL);
            });
        });
    });

    describe("isUITestLaunchAllowed", () => {
        it("returns true in __DEV__ regardless of config", () => {
            expect(isUITestLaunchAllowed(undefined)).toBe(true);
            expect(isUITestLaunchAllowed(null)).toBe(true);
            expect(isUITestLaunchAllowed({})).toBe(true);
        });

        it("returns false when __DEV__ is false unless SWAY_UITEST_NATIVE_DEBUG is '1'", () => {
            withDev(false, () => {
                expect(isUITestLaunchAllowed(undefined)).toBe(false);
                expect(isUITestLaunchAllowed(null)).toBe(false);
                expect(isUITestLaunchAllowed({})).toBe(false);
                expect(isUITestLaunchAllowed({ SWAY_UITEST_NATIVE_DEBUG: "0" })).toBe(false);
                expect(isUITestLaunchAllowed({ SWAY_UITEST_NATIVE_DEBUG: "true" })).toBe(false);
                expect(isUITestLaunchAllowed({ SWAY_UITEST_NATIVE_DEBUG: "" })).toBe(false);
                expect(isUITestLaunchAllowed({ SWAY_UITEST_NATIVE_DEBUG: "1" })).toBe(true);
            });
        });
    });

    describe("hasUITestLaunchConfig", () => {
        it("returns false for undefined, null, empty, or unhandled-only configs", () => {
            expect(hasUITestLaunchConfig(undefined)).toBe(false);
            expect(hasUITestLaunchConfig(null)).toBe(false);
            expect(hasUITestLaunchConfig({})).toBe(false);
            expect(
                hasUITestLaunchConfig({
                    SWAY_UITEST_API_URL: "",
                    SWAY_UITEST_RESET: "   ",
                    SWAY_UITEST_BEARER_TOKEN: "",
                }),
            ).toBe(false);
            expect(
                hasUITestLaunchConfig({
                    SWAY_UITEST_USER_ID: "42",
                    SWAY_UITEST_EMBEDDED_BUNDLE: "1",
                    SWAY_UITEST_NATIVE_DEBUG: "1",
                }),
            ).toBe(false);
        });

        it("returns true when any handled SWAY_UITEST_* key is non-empty in __DEV__", () => {
            expect(hasUITestLaunchConfig({ SWAY_UITEST_API_URL: "http://127.0.0.1:4567" })).toBe(true);
            expect(hasUITestLaunchConfig({ SWAY_UITEST_RESET: "1" })).toBe(true);
            expect(hasUITestLaunchConfig({ SWAY_UITEST_BEARER_TOKEN: "tok" })).toBe(true);
        });

        it("returns false when __DEV__ is false and SWAY_UITEST_NATIVE_DEBUG is absent or not '1'", () => {
            withDev(false, () => {
                expect(
                    hasUITestLaunchConfig({
                        SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                        SWAY_UITEST_RESET: "1",
                        SWAY_UITEST_BEARER_TOKEN: "tok",
                    }),
                ).toBe(false);
                expect(
                    hasUITestLaunchConfig({
                        SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                        SWAY_UITEST_NATIVE_DEBUG: "0",
                    }),
                ).toBe(false);
                expect(
                    hasUITestLaunchConfig({
                        SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                        SWAY_UITEST_NATIVE_DEBUG: "true",
                    }),
                ).toBe(false);
            });
        });

        it("returns true when __DEV__ is false and SWAY_UITEST_NATIVE_DEBUG is '1' with handled keys", () => {
            withDev(false, () => {
                expect(
                    hasUITestLaunchConfig({
                        SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                        SWAY_UITEST_NATIVE_DEBUG: "1",
                    }),
                ).toBe(true);
                expect(
                    hasUITestLaunchConfig({
                        SWAY_UITEST_RESET: "1",
                        SWAY_UITEST_NATIVE_DEBUG: "1",
                    }),
                ).toBe(true);
                expect(
                    hasUITestLaunchConfig({
                        SWAY_UITEST_BEARER_TOKEN: "tok",
                        SWAY_UITEST_NATIVE_DEBUG: "1",
                    }),
                ).toBe(true);
                expect(
                    hasUITestLaunchConfig({
                        SWAY_UITEST_EMBEDDED_BUNDLE: "1",
                        SWAY_UITEST_NATIVE_DEBUG: "1",
                    }),
                ).toBe(false);
            });
        });
    });

    describe("applySyncUITestConfig", () => {
        it("sets API base URL override and disables LogBox notifications", () => {
            applySyncUITestConfig({ SWAY_UITEST_API_URL: "http://127.0.0.1:4567/" });

            expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
            expect(ignoreAllLogsSpy).toHaveBeenCalledWith(true);
        });

        it("is a no-op when __DEV__ is false without SWAY_UITEST_NATIVE_DEBUG='1' or config has no handled flags", () => {
            applySyncUITestConfig(undefined);
            applySyncUITestConfig({});
            expect(getApiBaseUrl()).toBe(API_BASE_URL);
            expect(ignoreAllLogsSpy).not.toHaveBeenCalled();

            withDev(false, () => {
                applySyncUITestConfig({ SWAY_UITEST_API_URL: "http://127.0.0.1:4567" });
                applySyncUITestConfig({
                    SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                    SWAY_UITEST_NATIVE_DEBUG: "0",
                });
            });
            expect(getApiBaseUrl()).toBe(API_BASE_URL);
            expect(ignoreAllLogsSpy).not.toHaveBeenCalled();
        });

        it("sets API base URL override and disables LogBox when __DEV__ is false and SWAY_UITEST_NATIVE_DEBUG is '1'", () => {
            withDev(false, () => {
                applySyncUITestConfig({
                    SWAY_UITEST_API_URL: "http://127.0.0.1:4567/",
                    SWAY_UITEST_NATIVE_DEBUG: "1",
                });
                expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
                expect(ignoreAllLogsSpy).toHaveBeenCalledWith(true);
            });
        });

        it("does not throw if LogBox.ignoreAllLogs is missing", () => {
            const originalIgnore = LogBox.ignoreAllLogs;
            (LogBox as unknown as { ignoreAllLogs?: unknown }).ignoreAllLogs = undefined;
            try {
                expect(() => applySyncUITestConfig({ SWAY_UITEST_API_URL: "http://127.0.0.1:4567" })).not.toThrow();
                expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
            } finally {
                (LogBox as unknown as { ignoreAllLogs: typeof originalIgnore }).ignoreAllLogs = originalIgnore;
            }
        });
    });

    describe("prepareUITestLaunch", () => {
        it("does nothing when __DEV__ is false and SWAY_UITEST_NATIVE_DEBUG is absent or not '1'", async () => {
            const tokenClearSpy = jest.spyOn(tokenStore, "clear");
            const tokenSetSpy = jest.spyOn(tokenStore, "set");
            const sessionClearSpy = jest.spyOn(sessionStore, "clear");
            const sessionSetSpy = jest.spyOn(sessionStore, "set");
            const purgeAllSpy = jest.spyOn(cacheDb, "purgeAll");

            await withDev(false, async () => {
                await prepareUITestLaunch({
                    SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                    SWAY_UITEST_RESET: "1",
                    SWAY_UITEST_BEARER_TOKEN: "tok",
                    SWAY_UITEST_USER_ID: "7",
                });
                await prepareUITestLaunch({
                    SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                    SWAY_UITEST_RESET: "1",
                    SWAY_UITEST_BEARER_TOKEN: "tok",
                    SWAY_UITEST_USER_ID: "7",
                    SWAY_UITEST_NATIVE_DEBUG: "0",
                });
            });

            expect(getApiBaseUrl()).toBe(API_BASE_URL);
            expect(ignoreAllLogsSpy).not.toHaveBeenCalled();
            expect(tokenClearSpy).not.toHaveBeenCalled();
            expect(tokenSetSpy).not.toHaveBeenCalled();
            expect(sessionClearSpy).not.toHaveBeenCalled();
            expect(sessionSetSpy).not.toHaveBeenCalled();
            expect(purgeAllSpy).not.toHaveBeenCalled();
        });

        it("runs reset, URL override, and session seeding when __DEV__ is false and SWAY_UITEST_NATIVE_DEBUG is '1'", async () => {
            const bootstrapPurgeSpy = jest.spyOn(bootstrapCache, "purge").mockResolvedValue();
            const purgeAllSpy = jest.spyOn(cacheDb, "purgeAll").mockResolvedValue();
            const prefsDeleteSpy = jest.spyOn(prefsCache, "delete").mockResolvedValue();

            await withDev(false, async () => {
                await prepareUITestLaunch({
                    SWAY_UITEST_API_URL: "http://127.0.0.1:4567/",
                    SWAY_UITEST_RESET: "1",
                    SWAY_UITEST_BEARER_TOKEN: "embedded-token",
                    SWAY_UITEST_USER_ID: "19",
                    SWAY_UITEST_NATIVE_DEBUG: "1",
                });
                expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
            });

            expect(ignoreAllLogsSpy).toHaveBeenCalledWith(true);
            expect(bootstrapPurgeSpy).toHaveBeenCalledTimes(1);
            expect(purgeAllSpy).toHaveBeenCalledTimes(1);
            expect(prefsDeleteSpy).toHaveBeenCalledWith(PREFS_KEYS.selectedSwayLocaleId);
            expect(await tokenStore.get()).toBe("embedded-token");
            expect(await sessionStore.get()).toEqual({
                bearer_token: "embedded-token",
                device_id: 1,
                user_id: 19,
                expires_at: "2099-01-01T00:00:00Z",
            });
        });

        it("resets all stores and caches when SWAY_UITEST_RESET is '1'", async () => {
            await tokenStore.set("stale-token");
            await sessionStore.set({
                bearer_token: "stale-token",
                device_id: 9,
                user_id: 99,
                expires_at: "2099-01-01T00:00:00Z",
            });
            localeOverride.set(12);
            useBillsModule.capturedCategoriesByLocale[12] = ["Housing"];

            const bootstrapPurgeSpy = jest.spyOn(bootstrapCache, "purge").mockResolvedValue();
            const purgeAllSpy = jest.spyOn(cacheDb, "purgeAll").mockResolvedValue();
            const prefsDeleteSpy = jest.spyOn(prefsCache, "delete").mockResolvedValue();
            const localeClearSpy = jest.spyOn(localeOverride, "clear");
            const clearCategoriesSpy = jest.spyOn(useBillsModule, "clearCapturedCategories");
            const destroyConsumerSpy = jest.spyOn(consumerModule, "destroyConsumer");

            await prepareUITestLaunch({
                SWAY_UITEST_API_URL: "http://127.0.0.1:4567",
                SWAY_UITEST_RESET: "1",
            });

            expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
            expect(ignoreAllLogsSpy).toHaveBeenCalledWith(true);
            expect(await tokenStore.get()).toBeNull();
            expect(await sessionStore.get()).toBeNull();
            expect(bootstrapPurgeSpy).toHaveBeenCalledTimes(1);
            expect(purgeAllSpy).toHaveBeenCalledTimes(1);
            expect(prefsDeleteSpy).toHaveBeenCalledWith(PREFS_KEYS.selectedSwayLocaleId);
            expect(localeClearSpy).toHaveBeenCalledTimes(1);
            expect(localeOverride.get()).toBeNull();
            expect(clearCategoriesSpy).toHaveBeenCalledTimes(1);
            expect(useBillsModule.capturedCategoriesByLocale[12]).toBeUndefined();
            expect(destroyConsumerSpy).toHaveBeenCalledTimes(1);
        });

        it("continues remaining reset steps when an individual cleanup step throws", async () => {
            const purgeAllSpy = jest.spyOn(cacheDb, "purgeAll").mockRejectedValue(new Error("no such table"));
            const bootstrapPurgeSpy = jest.spyOn(bootstrapCache, "purge").mockResolvedValue();
            const prefsDeleteSpy = jest.spyOn(prefsCache, "delete").mockRejectedValue(new Error("sqlite closed"));
            const destroyConsumerSpy = jest.spyOn(consumerModule, "destroyConsumer");

            await expect(prepareUITestLaunch({ SWAY_UITEST_RESET: "1" })).resolves.toBeUndefined();

            expect(purgeAllSpy).toHaveBeenCalledTimes(1);
            expect(bootstrapPurgeSpy).toHaveBeenCalledTimes(1);
            expect(prefsDeleteSpy).toHaveBeenCalledWith(PREFS_KEYS.selectedSwayLocaleId);
            expect(destroyConsumerSpy).toHaveBeenCalledTimes(1);
        });

        it("seeds tokenStore and sessionStore with parsed positive userId", async () => {
            await prepareUITestLaunch({
                SWAY_UITEST_BEARER_TOKEN: "uitest-token-abc",
                SWAY_UITEST_USER_ID: "42",
            });

            expect(await tokenStore.get()).toBe("uitest-token-abc");
            expect(await sessionStore.get()).toEqual({
                bearer_token: "uitest-token-abc",
                device_id: 1,
                user_id: 42,
                expires_at: "2099-01-01T00:00:00Z",
            });
        });

        it.each([undefined, "", "0", "-5", "abc"])(
            "falls back user_id to 1 when SWAY_UITEST_USER_ID is %p",
            async (rawUserId) => {
                await prepareUITestLaunch({
                    SWAY_UITEST_BEARER_TOKEN: "uitest-token-fallback",
                    SWAY_UITEST_USER_ID: rawUserId,
                });

                expect(await sessionStore.get()).toEqual({
                    bearer_token: "uitest-token-fallback",
                    device_id: 1,
                    user_id: 1,
                    expires_at: "2099-01-01T00:00:00Z",
                });
            },
        );

        it("resets stores before seeding tokenStore and sessionStore when both flags are set", async () => {
            const events: string[] = [];
            jest.spyOn(tokenStore, "clear").mockImplementation(async () => {
                events.push("token.clear");
            });
            jest.spyOn(sessionStore, "clear").mockImplementation(async () => {
                events.push("session.clear");
            });
            jest.spyOn(bootstrapCache, "purge").mockResolvedValue();
            jest.spyOn(cacheDb, "purgeAll").mockResolvedValue();
            jest.spyOn(prefsCache, "delete").mockResolvedValue();
            jest.spyOn(tokenStore, "set").mockImplementation(async () => {
                events.push("token.set");
            });
            jest.spyOn(sessionStore, "set").mockImplementation(async () => {
                events.push("session.set");
            });

            await prepareUITestLaunch({
                SWAY_UITEST_RESET: "1",
                SWAY_UITEST_BEARER_TOKEN: "fresh-token",
                SWAY_UITEST_USER_ID: "7",
            });

            expect(events.indexOf("token.clear")).toBeLessThan(events.indexOf("token.set"));
            expect(events.indexOf("session.clear")).toBeLessThan(events.indexOf("session.set"));
        });
    });

    describe("runtime callers use overridden API base URL", () => {
        it("apiClient.get sends requests to the overridden URL", async () => {
            setApiBaseUrlOverride("http://127.0.0.1:4567/");
            (global.fetch as jest.Mock).mockResolvedValueOnce({
                ok: true,
                status: 200,
                text: async () => JSON.stringify({ ok: true }),
            } as unknown as Response);

            await apiClient.get("/api/v1/bootstrap");

            const [url] = (global.fetch as jest.Mock).mock.calls[0];
            expect(url).toBe("http://127.0.0.1:4567/api/v1/bootstrap");
        });

        it("useReachability probes /up on the overridden URL", async () => {
            setApiBaseUrlOverride("http://127.0.0.1:4567");
            (global.fetch as jest.Mock).mockResolvedValue({ ok: true, status: 200 } as unknown as Response);

            const { unmount } = renderHook(() => useReachability());
            await waitFor(() => expect(global.fetch).toHaveBeenCalled());

            const [url] = (global.fetch as jest.Mock).mock.calls[0];
            expect(url).toBe("http://127.0.0.1:4567/up");
            unmount();
        });

        it("useShareBill builds share URLs against the overridden URL", async () => {
            setApiBaseUrlOverride("http://127.0.0.1:4567");
            const shareSpy = jest
                .spyOn(Share, "share")
                .mockResolvedValue({ action: "sharedAction", activityType: undefined });

            const { result } = renderHook(() => useShareBill());
            await act(async () => {
                await result.current.shareBill({ id: 42 });
            });

            expect(shareSpy).toHaveBeenCalledWith({
                message: "http://127.0.0.1:4567/bills/42",
                url: "http://127.0.0.1:4567/bills/42",
            });
        });

        it("getConsumer connects ActionCable to the overridden WebSocket URL", async () => {
            setApiBaseUrlOverride("http://127.0.0.1:4567");

            await consumerModule.getConsumer("tok-1");

            expect(createConsumer).toHaveBeenCalledWith("ws://127.0.0.1:4567/cable?token=tok-1");
        });
    });

    describe("App launch gating", () => {
        beforeEach(() => {
            (global.fetch as jest.Mock).mockResolvedValue({
                ok: true,
                status: 200,
                text: async () =>
                    JSON.stringify({
                        current_user: null,
                        locale: null,
                        sway_locales: [],
                        feature_flags: {},
                        unread_notification_count: 0,
                        min_supported_version: "1.0.0",
                        latest_version: "1.0.0",
                    }),
            } as unknown as Response);
        });

        it("renders immediately without extra launch-prep ticks when swayUITest is absent", async () => {
            const view = render(React.createElement(App));

            expect(view.toJSON()).not.toBeNull();
            expect(ignoreAllLogsSpy).not.toHaveBeenCalled();
            await waitFor(() => expect(screen.getByTestId("root-navigator")).toBeTruthy());
            await waitFor(() => expect(global.fetch).toHaveBeenCalled());
            const [url] = (global.fetch as jest.Mock).mock.calls[0];
            expect(url).toBe(`${API_BASE_URL}/api/v1/bootstrap`);
            view.unmount();
        });

        it("renders immediately when swayUITest only carries SWAY_UITEST_EMBEDDED_BUNDLE", async () => {
            const view = render(
                React.createElement<{ swayUITest?: SwayUITestLaunchProps }>(App, {
                    swayUITest: { SWAY_UITEST_EMBEDDED_BUNDLE: "1" },
                }),
            );

            expect(view.toJSON()).not.toBeNull();
            expect(ignoreAllLogsSpy).not.toHaveBeenCalled();
            await waitFor(() => expect(screen.getByTestId("root-navigator")).toBeTruthy());
            await waitFor(() => expect(global.fetch).toHaveBeenCalled());
            view.unmount();
        });

        it("holds child rendering until prepareUITestLaunch finishes, then fetches with overridden URL and seeded token", async () => {
            let resolvePurge: (() => void) | undefined;
            jest.spyOn(cacheDb, "purgeAll").mockImplementation(
                () =>
                    new Promise<void>((resolve) => {
                        resolvePurge = resolve;
                    }),
            );
            jest.spyOn(bootstrapCache, "purge").mockResolvedValue();
            jest.spyOn(prefsCache, "delete").mockResolvedValue();

            const swayUITest: SwayUITestLaunchProps = {
                SWAY_UITEST_API_URL: "http://127.0.0.1:4567/",
                SWAY_UITEST_RESET: "1",
                SWAY_UITEST_BEARER_TOKEN: "seeded-ui-token",
                SWAY_UITEST_USER_ID: "77",
            };

            const view = render(React.createElement<{ swayUITest?: SwayUITestLaunchProps }>(App, { swayUITest }));

            expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
            expect(ignoreAllLogsSpy).toHaveBeenCalledWith(true);
            expect(view.toJSON()).toBeNull();
            expect(screen.queryByTestId("root-navigator")).toBeNull();
            expect(global.fetch).not.toHaveBeenCalled();

            await waitFor(() => expect(resolvePurge).toBeDefined());
            expect(view.toJSON()).toBeNull();
            expect(global.fetch).not.toHaveBeenCalled();

            await act(async () => {
                resolvePurge?.();
            });

            await waitFor(() => expect(screen.getByTestId("root-navigator")).toBeTruthy());
            await waitFor(() => expect(global.fetch).toHaveBeenCalled());
            const [url, init] = (global.fetch as jest.Mock).mock.calls[0];
            expect(url).toBe("http://127.0.0.1:4567/api/v1/bootstrap");
            expect(init.headers["Authorization"]).toBe("Bearer seeded-ui-token");
            view.unmount();
        });

        it("ignores swayUITest and renders immediately when __DEV__ is false without SWAY_UITEST_NATIVE_DEBUG", async () => {
            await withDev(false, async () => {
                const swayUITest: SwayUITestLaunchProps = {
                    SWAY_UITEST_API_URL: "http://127.0.0.1:4567/",
                    SWAY_UITEST_RESET: "1",
                    SWAY_UITEST_BEARER_TOKEN: "seeded-ui-token",
                    SWAY_UITEST_USER_ID: "77",
                };

                const view = render(React.createElement<{ swayUITest?: SwayUITestLaunchProps }>(App, { swayUITest }));

                expect(getApiBaseUrl()).toBe(API_BASE_URL);
                expect(ignoreAllLogsSpy).not.toHaveBeenCalled();
                expect(view.toJSON()).not.toBeNull();
                await waitFor(() => expect(screen.getByTestId("root-navigator")).toBeTruthy());
                await waitFor(() => expect(global.fetch).toHaveBeenCalled());
                const [url, init] = (global.fetch as jest.Mock).mock.calls[0];
                expect(url).toBe(`${API_BASE_URL}/api/v1/bootstrap`);
                expect(init.headers["Authorization"]).toBeUndefined();
                view.unmount();
            });
        });

        it("holds child rendering and applies overrides when __DEV__ is false with SWAY_UITEST_NATIVE_DEBUG='1'", async () => {
            let resolvePurge: (() => void) | undefined;
            jest.spyOn(cacheDb, "purgeAll").mockImplementation(
                () =>
                    new Promise<void>((resolve) => {
                        resolvePurge = resolve;
                    }),
            );
            jest.spyOn(bootstrapCache, "purge").mockResolvedValue();
            jest.spyOn(prefsCache, "delete").mockResolvedValue();

            await withDev(false, async () => {
                const swayUITest: SwayUITestLaunchProps = {
                    SWAY_UITEST_API_URL: "http://127.0.0.1:4567/",
                    SWAY_UITEST_RESET: "1",
                    SWAY_UITEST_BEARER_TOKEN: "embedded-ui-token",
                    SWAY_UITEST_USER_ID: "88",
                    SWAY_UITEST_EMBEDDED_BUNDLE: "1",
                    SWAY_UITEST_NATIVE_DEBUG: "1",
                };

                const view = render(React.createElement<{ swayUITest?: SwayUITestLaunchProps }>(App, { swayUITest }));

                expect(getApiBaseUrl()).toBe("http://127.0.0.1:4567");
                expect(ignoreAllLogsSpy).toHaveBeenCalledWith(true);
                expect(view.toJSON()).toBeNull();
                expect(screen.queryByTestId("root-navigator")).toBeNull();
                expect(global.fetch).not.toHaveBeenCalled();

                await waitFor(() => expect(resolvePurge).toBeDefined());
                expect(view.toJSON()).toBeNull();
                expect(global.fetch).not.toHaveBeenCalled();

                await act(async () => {
                    resolvePurge?.();
                });

                await waitFor(() => expect(screen.getByTestId("root-navigator")).toBeTruthy());
                await waitFor(() => expect(global.fetch).toHaveBeenCalled());
                const [url, init] = (global.fetch as jest.Mock).mock.calls[0];
                expect(url).toBe("http://127.0.0.1:4567/api/v1/bootstrap");
                expect(init.headers["Authorization"]).toBe("Bearer embedded-ui-token");
                view.unmount();
            });
        });
    });
});
