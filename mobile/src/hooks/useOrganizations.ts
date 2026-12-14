// @lat: [[mobile-organizations-hook#Payload fields]]
import { useCallback, useEffect, useRef, useState } from "react";

import { apiClient } from "../api/client";
import { ApiRequestError } from "../api/errors";

export interface OrganizationRecord {
    id: number;
    name: string;
    icon_url?: string | null;
    sway_locale_id?: number | null;
    sway_locale_slug?: string | null;
    created_at?: string;
    managed_on_sway: boolean;
}

// @lat: [[mobile-organizations-hook#Payload fields]]
export interface OrgFollowPref {
    follow_id: number;
    notify_on_new_position: boolean;
    notify_on_support_change: boolean;
    notify_on_summary_change: boolean;
    notification_cadence: "every_change" | "daily" | "weekly";
    muted: boolean;
}

// @lat: [[mobile-organizations-hook#Payload fields]]
export interface OrgDefaultPrefs {
    notify_on_new_position: boolean;
    notify_on_support_change: boolean;
    notify_on_summary_change: boolean;
    notification_cadence: "every_change" | "daily" | "weekly";
}

export interface OrganizationsPayload {
    organizations: OrganizationRecord[];
    applied_filters?: { locale_id?: string | null };
    // @lat: [[mobile-organizations-hook#Payload fields]]
    user_follows?: Record<number, number>;
    is_member_of_org_ids?: number[];
    user_follow_prefs?: Record<number, OrgFollowPref>;
    current_user_org_defaults?: OrgDefaultPrefs;
}

export interface OrgFilters {
    swayLocaleId?: number;
}

export interface UseOrganizationsResult {
    data: OrganizationsPayload | null;
    loading: boolean;
    error: Error | null;
    refresh: () => Promise<void>;
    isOnline: boolean;
}

export function useOrganizations(filters: OrgFilters = {}): UseOrganizationsResult {
    const [data, setData] = useState<OrganizationsPayload | null>(null);
    const [loading, setLoading] = useState<boolean>(true);
    const [error, setError] = useState<Error | null>(null);
    const [isOnline, setIsOnline] = useState<boolean>(true);
    const [prevLocaleId, setPrevLocaleId] = useState<number | undefined>(filters.swayLocaleId);

    if (filters.swayLocaleId !== prevLocaleId) {
        setPrevLocaleId(filters.swayLocaleId);
        setData(null);
        setLoading(true);
        setError(null);
    }

    const mountedRef = useRef<boolean>(true);
    const generationRef = useRef<number>(0);
    const abortRef = useRef<AbortController | null>(null);

    useEffect(() => {
        mountedRef.current = true;
        return () => {
            mountedRef.current = false;
            generationRef.current += 1;
            abortRef.current?.abort();
            abortRef.current = null;
        };
    }, []);

    const refresh = useCallback(async () => {
        if (!mountedRef.current) return;
        generationRef.current += 1;
        const currentGen = generationRef.current;
        abortRef.current?.abort();
        if (filters.swayLocaleId != null && (!Number.isFinite(filters.swayLocaleId) || filters.swayLocaleId <= 0)) {
            abortRef.current = null;
            setData(null);
            setLoading(true);
            setError(null);
            return;
        }
        const controller = new AbortController();
        abortRef.current = controller;

        setLoading(true);
        setError(null);
        try {
            const qs = new URLSearchParams();
            if (filters.swayLocaleId != null) qs.set("sway_locale_id", String(filters.swayLocaleId));
            const path = `/public/organizations${qs.toString() ? `?${qs.toString()}` : ""}`;
            const payload = await apiClient.get<OrganizationsPayload>(path, { signal: controller.signal });
            if (!mountedRef.current || generationRef.current !== currentGen || controller.signal.aborted) return;
            setData(payload);
            setIsOnline(true);
        } catch (e: unknown) {
            if (!mountedRef.current || generationRef.current !== currentGen || controller.signal.aborted) return;
            if (e instanceof ApiRequestError && e.code === "aborted") return;
            setError(e instanceof Error ? e : new Error(String(e)));
            setIsOnline(false);
        } finally {
            if (mountedRef.current && generationRef.current === currentGen && !controller.signal.aborted) {
                setLoading(false);
            }
        }
    }, [filters.swayLocaleId]);

    useEffect(() => {
        void refresh();
        return () => {
            generationRef.current += 1;
            abortRef.current?.abort();
            abortRef.current = null;
        };
    }, [refresh]);

    return { data, loading, error, refresh, isOnline };
}
