import { router } from "@inertiajs/react";
import { useCallback, useEffect, useRef, useState } from "react";
import type { sway } from "sway";

import { isBillDiffFresh } from "app/frontend/sway_utils/legislationDiff";

interface IUseLazyBillDiffOptions {
    billId: number | null;
    summary: sway.IBillDiffSummary | null | undefined;
    diff: sway.IBillDiff | null | undefined;
    alwaysRefetch?: boolean;
}

interface IUseLazyBillDiffResult {
    isOpen: boolean;
    loading: boolean;
    loadError: boolean;
    visibleDiff: sway.IBillDiff | null | undefined;
    fetchDiff: () => void;
    handleOpen: () => void;
    handleOpenChange: (nextOpen: boolean) => void;
}

interface IBillDiffState {
    billId: number | null;
    open: boolean;
    loading: boolean;
    loadError: boolean;
    lastDiff: sway.IBillDiff | null;
    staleDiff: sway.IBillDiff | null;
}

export const useLazyBillDiff = ({
    billId,
    summary,
    diff,
    alwaysRefetch = false,
}: IUseLazyBillDiffOptions): IUseLazyBillDiffResult => {
    const [state, setState] = useState<IBillDiffState>({
        billId,
        open: false,
        loading: false,
        loadError: false,
        lastDiff: diff ?? null,
        staleDiff: null,
    });
    const latestRequest = useRef(0);

    let activeState = state;
    if (state.billId !== billId) {
        activeState = {
            billId,
            open: false,
            loading: false,
            loadError: false,
            lastDiff: diff ?? null,
            staleDiff: state.lastDiff,
        };
        setState(activeState);
    } else if (state.lastDiff !== (diff ?? null)) {
        activeState = { ...state, lastDiff: diff ?? null };
        setState(activeState);
    }

    useEffect(() => {
        latestRequest.current += 1;

        return () => {
            latestRequest.current += 1;
        };
    }, [billId]);

    const fetchDiff = useCallback(() => {
        const requestId = ++latestRequest.current;
        setState((prev) => ({ ...prev, loading: true, loadError: false }));
        router.reload({
            only: ["bill_diff", "bill_diff_summary"],
            onSuccess: (page) => {
                if (requestId !== latestRequest.current) return;
                if (!(page.props as Partial<sway.IPageProps>).bill_diff) {
                    setState((prev) => (prev.billId === billId ? { ...prev, loadError: true } : prev));
                }
            },
            onError: () => {
                if (requestId !== latestRequest.current) return;
                setState((prev) => (prev.billId === billId ? { ...prev, loadError: true } : prev));
            },
            onHttpException: () => {
                if (requestId === latestRequest.current) {
                    setState((prev) => (prev.billId === billId ? { ...prev, loadError: true } : prev));
                }
                return false;
            },
            onNetworkError: () => {
                if (requestId === latestRequest.current) {
                    setState((prev) => (prev.billId === billId ? { ...prev, loadError: true } : prev));
                }
                return false;
            },
            onFinish: () => {
                if (requestId !== latestRequest.current) return;
                setState((prev) => (prev.billId === billId ? { ...prev, loading: false } : prev));
            },
        });
    }, [billId]);

    const isStalePriorDiff = activeState.staleDiff !== null && diff === activeState.staleDiff;
    const isFresh = !isStalePriorDiff && isBillDiffFresh(diff, summary);
    const isOpen = billId !== null && activeState.open;
    const loading = activeState.loading;
    const loadError = activeState.loadError;
    const visibleDiff = loadError || isStalePriorDiff ? null : loading && !isFresh ? null : diff;

    const handleOpen = useCallback(() => {
        if (billId === null) return;
        if (alwaysRefetch || !diff || !isFresh) {
            setState((prev) => ({ ...prev, billId, open: true }));
            fetchDiff();
        } else {
            latestRequest.current += 1;
            setState((prev) => ({ ...prev, billId, open: true, loading: false, loadError: false }));
        }
    }, [alwaysRefetch, billId, diff, fetchDiff, isFresh]);

    const handleOpenChange = useCallback(
        (nextOpen: boolean) => {
            if (!nextOpen) {
                setState((prev) => ({ ...prev, open: false }));
            } else {
                handleOpen();
            }
        },
        [handleOpen],
    );

    return {
        isOpen,
        loading,
        loadError,
        visibleDiff,
        fetchDiff,
        handleOpen,
        handleOpenChange,
    };
};
