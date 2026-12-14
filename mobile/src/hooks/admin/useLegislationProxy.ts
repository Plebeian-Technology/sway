import { useCallback, useRef, useState } from "react";
import { useFocusEffect } from "@react-navigation/native";

import { apiClient } from "../../api/client";
import { Routes } from "../../api/routes";
import { usePolling } from "./usePolling";

export interface LegislationProxyStatus {
    state: "online" | "blocked" | "disabled" | "unavailable";
    exit_id: string | null;
    ipv4: string | null;
    ipv6: string | null;
    verified_at_4: number | null;
    verified_at_6: number | null;
    established: number | null;
    rejected: number | null;
    started_at: number | null;
    last_established_at: number | null;
    last_rejected_at: number | null;
}

export function useLegislationProxy() {
    const [proxy, setProxy] = useState<LegislationProxyStatus | null>(null);
    const [refreshing, setRefreshing] = useState(false);
    const [error, setError] = useState<string | null>(null);
    const request = useRef<{ controller: AbortController; manual: boolean } | null>(null);

    const refresh = useCallback(async (manual = false) => {
        if (!manual && request.current?.manual) return;
        request.current?.controller.abort();
        const controller = new AbortController();
        request.current = { controller, manual };
        setRefreshing(manual);
        try {
            const result = await apiClient.get<{ proxy: LegislationProxyStatus }>(Routes.adminLegislationProxy(), {
                signal: controller.signal,
            });
            if (controller.signal.aborted) return;
            setProxy(result.proxy);
            setError(null);
        } catch (e: unknown) {
            if (controller.signal.aborted) return;
            setError(e instanceof Error ? e.message : String(e));
        } finally {
            if (!controller.signal.aborted) {
                request.current = null;
                setRefreshing(false);
            }
        }
    }, []);

    useFocusEffect(
        useCallback(() => {
            void refresh();
            return () => {
                request.current?.controller.abort();
                request.current = null;
            };
        }, [refresh]),
    );
    usePolling(refresh, true, 30_000);

    return { proxy, refreshing, error, refresh };
}
