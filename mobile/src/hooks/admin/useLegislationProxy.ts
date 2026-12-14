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
    const [loading, setLoading] = useState(true);
    const [error, setError] = useState<string | null>(null);
    const request = useRef<AbortController | null>(null);

    const refresh = useCallback(async () => {
        request.current?.abort();
        const controller = new AbortController();
        request.current = controller;
        setLoading(true);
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
            if (!controller.signal.aborted) setLoading(false);
        }
    }, []);

    useFocusEffect(
        useCallback(() => {
            void refresh();
            return () => request.current?.abort();
        }, [refresh]),
    );
    usePolling(refresh, true, 30_000);

    return { proxy, loading, error, refresh };
}
