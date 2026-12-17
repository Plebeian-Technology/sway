// @lat: [[mobile-secure-store-key-separation#sessionStore: the whole session record, so signOut can revoke the device]]
import Constants from "expo-constants";

interface ExtraConfig {
    apiBaseUrl?: string;
}

const extra = (Constants.expoConfig?.extra ?? {}) as ExtraConfig;

// @lat: [[mobile-expo-config#Deployment identifiers come from the environment#The simulator build uses the dev tunnel when one is configured]]
const metroApiBaseUrl = __DEV__ ? process.env.EXPO_PUBLIC_API_URL : undefined;

export const API_BASE_URL: string = metroApiBaseUrl || (extra.apiBaseUrl ?? "https://app.sway.vote");

let apiBaseUrlOverride: string | null = null;

export function getApiBaseUrl(): string {
    return apiBaseUrlOverride ?? API_BASE_URL;
}

export function setApiBaseUrlOverride(url: string | null, options?: { allowEmbeddedDebug?: boolean }): void {
    const allowed = (typeof __DEV__ !== "undefined" && __DEV__) || options?.allowEmbeddedDebug === true;
    if (!allowed) return;
    const normalized = url ? url.replace(/\/+$/, "") : null;
    apiBaseUrlOverride = normalized || null;
}

// @lat: [[mobile-secure-store-key-separation#tokenStore: only the bearer token, on purpose]]
export const BEARER_TOKEN_KEY = "sway_bearer_token";

export const SESSION_ENVELOPE_KEY = "sway.session";
