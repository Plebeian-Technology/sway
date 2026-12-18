// @lat: [[mobile-bill-creator#The bill creator screen]]
import { useCallback, useEffect, useRef, useState } from "react";

import { apiClient } from "../../api/client";
import { Routes } from "../../api/routes";
import { ApiRequestError } from "../../api/errors";
import { useBillCreatorSwayLocaleId } from "./useBillCreatorSwayLocaleId";

export const BILL_CREATOR_TABS = ["creator", "schedule", "pipeline", "summary", "positions"] as const;

export type BillCreatorTab = (typeof BILL_CREATOR_TABS)[number];

export interface BillCreatorProps {
    bill?: { id: number | null; external_id: string | null; title: string | null; sway_locale_id?: number | null };
    [prop: string]: unknown;
}

export interface BillCreatorTabProps {
    billId: number | null;
    data: BillCreatorProps;
    refresh: () => Promise<void>;
    refreshing?: boolean;
    onReviewDraft?: (revisionId: number | null) => void;
}

export interface UseBillCreatorResult {
    data: BillCreatorProps | null;
    loading: boolean;
    error: Error | null;
    refresh: () => Promise<void>;
}

export function useBillCreator(
    billId: number | null,
    tab: BillCreatorTab,
    query?: Record<string, string | number>,
): UseBillCreatorResult {
    const swayLocaleId = useBillCreatorSwayLocaleId();
    const newBillSwayLocaleId = billId === null ? swayLocaleId : null;
    const [response, setResponse] = useState<{
        data: BillCreatorProps;
        swayLocaleId: number | null;
        billId: number | null;
        tab: BillCreatorTab;
    } | null>(null);
    const [loading, setLoading] = useState<boolean>(true);
    const [error, setError] = useState<Error | null>(null);
    const abortRef = useRef<AbortController | null>(null);
    const activeRefresh = useRef<UseBillCreatorResult["refresh"] | null>(null);
    const path = Routes.adminBillCreatorTab(billId, tab, query);

    const refresh = useCallback(async () => {
        if (activeRefresh.current !== refresh) return;
        abortRef.current?.abort();
        const ctrl = new AbortController();
        abortRef.current = ctrl;
        setLoading(true);
        try {
            const res = await apiClient.get<BillCreatorProps>(path, {
                signal: ctrl.signal,
            });
            if (ctrl.signal.aborted) return;
            setResponse({ data: res, swayLocaleId: newBillSwayLocaleId, billId, tab });
            setError(null);
        } catch (e: unknown) {
            if (ctrl.signal.aborted || (e instanceof ApiRequestError && e.code === "aborted")) {
                return;
            }
            setError(e instanceof Error ? e : new Error(String(e)));
        } finally {
            if (abortRef.current === ctrl) {
                setLoading(false);
            }
        }
    }, [path, newBillSwayLocaleId, billId, tab]);

    useEffect(() => {
        setError(null);
    }, [billId, tab, newBillSwayLocaleId]);

    useEffect(() => {
        activeRefresh.current = refresh;
        void refresh();
        return () => {
            activeRefresh.current = null;
            abortRef.current?.abort();
        };
    }, [refresh]);

    // @lat: [[mobile-bill-creator#The bill creator screen#A tab never sees another tab's props]]
    const current = response?.billId === billId && response.tab === tab ? response : null;
    const keepForm = current && billId === null && tab === "creator";
    const data = current?.swayLocaleId === newBillSwayLocaleId ? current.data : keepForm ? {} : null;
    return { data, loading, error, refresh };
}
