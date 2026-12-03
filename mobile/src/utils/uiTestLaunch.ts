import { LogBox } from "react-native";

import { sessionStore } from "../auth/sessionStore";
import { tokenStore } from "../auth/tokenStore";
import { bootstrapCache } from "../cache/bootstrapCache";
import { purgeAll } from "../cache/db";
import { PREFS_KEYS, prefsCache } from "../cache/prefsCache";
import { destroyConsumer } from "../channels/consumer";
import { setApiBaseUrlOverride } from "../constants/api";
import { clearCapturedCategories } from "../hooks/useBills";
import { localeOverride } from "../state/localeOverride";

export interface SwayUITestLaunchProps {
    SWAY_UITEST_API_URL?: string;
    SWAY_UITEST_RESET?: string;
    SWAY_UITEST_BEARER_TOKEN?: string;
    SWAY_UITEST_USER_ID?: string;
    SWAY_UITEST_EMBEDDED_BUNDLE?: string;
    SWAY_UITEST_NATIVE_DEBUG?: string;
}

function isDevRuntime(): boolean {
    return typeof __DEV__ !== "undefined" && __DEV__;
}

export function isUITestLaunchAllowed(config?: SwayUITestLaunchProps | null): boolean {
    return isDevRuntime() || config?.SWAY_UITEST_NATIVE_DEBUG === "1";
}

function hasValue(value: string | undefined): boolean {
    return typeof value === "string" && value.trim().length > 0;
}

async function runSafely(step: () => unknown): Promise<void> {
    try {
        await step();
    } catch {}
}

export function hasUITestLaunchConfig(config?: SwayUITestLaunchProps | null): boolean {
    if (!config || !isUITestLaunchAllowed(config)) return false;
    return (
        hasValue(config.SWAY_UITEST_API_URL) ||
        hasValue(config.SWAY_UITEST_RESET) ||
        hasValue(config.SWAY_UITEST_BEARER_TOKEN)
    );
}

export function applySyncUITestConfig(config?: SwayUITestLaunchProps | null): void {
    if (!config || !isUITestLaunchAllowed(config) || !hasUITestLaunchConfig(config)) return;
    const apiUrl = config.SWAY_UITEST_API_URL?.trim();
    if (apiUrl) {
        setApiBaseUrlOverride(apiUrl, { allowEmbeddedDebug: config.SWAY_UITEST_NATIVE_DEBUG === "1" });
    }
    if (typeof LogBox?.ignoreAllLogs === "function") {
        LogBox.ignoreAllLogs(true);
    }
}

export async function prepareUITestLaunch(config?: SwayUITestLaunchProps | null): Promise<void> {
    if (!config || !isUITestLaunchAllowed(config) || !hasUITestLaunchConfig(config)) return;

    applySyncUITestConfig(config);

    if (config.SWAY_UITEST_RESET === "1") {
        const cleanupSteps: (() => unknown)[] = [
            () => tokenStore.clear(),
            () => sessionStore.clear(),
            () => bootstrapCache.purge(),
            () => purgeAll(),
            () => prefsCache.delete(PREFS_KEYS.selectedSwayLocaleId),
            () => localeOverride.clear(),
            () => clearCapturedCategories(),
            () => destroyConsumer(),
        ];
        for (const step of cleanupSteps) {
            await runSafely(step);
        }
    }

    const token = config.SWAY_UITEST_BEARER_TOKEN;
    if (typeof token === "string" && token.trim().length > 0) {
        const parsedUserId = Number.parseInt(config.SWAY_UITEST_USER_ID ?? "1", 10);
        const userId = Number.isFinite(parsedUserId) && parsedUserId > 0 ? parsedUserId : 1;
        await tokenStore.set(token);
        await sessionStore.set({
            bearer_token: token,
            device_id: 1,
            user_id: userId,
            expires_at: "2099-01-01T00:00:00Z",
        });
    }
}
