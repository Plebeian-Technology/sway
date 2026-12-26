import { useCallback, useEffect, useRef, useState } from "react";

import { navigateWithParams, setQueryParamCleared } from "app/frontend/sway_utils/url_navigation";

// @lat: [[query-parameter-namespaces#Backward compatibility and dual-reading]]
interface IDebouncedUrlSearchConfig {
    only: string[];
    resetParams?: string[];
    reset?: string[];
    errorTitle: string;
    param: string;
    committedValue?: string;
    updateParams?: (params: URLSearchParams) => void;
    legacyAliases?: string[];
    debounceMs?: number;
    paused?: boolean;
    discardDraftOnFailure?: boolean;
}

// @lat: [[query-parameter-navigation-carry#The cleared-on-purpose signal]]
const DEFAULT_SEARCH_DEBOUNCE_MS = 350;

// @lat: [[query-parameter-navigation-carry#The cleared-on-purpose signal]]
export const useDebouncedUrlSearch = ({
    only,
    resetParams = [],
    reset,
    errorTitle,
    param,
    committedValue,
    updateParams,
    legacyAliases = [],
    debounceMs = DEFAULT_SEARCH_DEBOUNCE_MS,
    paused = false,
    discardDraftOnFailure = false,
}: IDebouncedUrlSearchConfig) => {
    const committed =
        committedValue ??
        (() => {
            if (typeof window === "undefined") return "";
            const searchParams = new URLSearchParams(window.location.search);
            if (searchParams.has(param)) {
                return searchParams.get(param) ?? "";
            }
            for (const alias of legacyAliases) {
                if (searchParams.has(alias)) {
                    return searchParams.get(alias) ?? "";
                }
            }
            return "";
        })();

    // @lat: [[query-parameter-navigation-carry#The cleared-on-purpose signal]]
    const [draft, setDraft] = useState<string | null>(null);
    const [lastCommitted, setLastCommitted] = useState(committed);
    if (committed !== lastCommitted) {
        setLastCommitted(committed);
        if (draft !== null && draft.trim() === committed) {
            setDraft(null);
        }
    }
    const value = draft ?? committed;

    // @lat: [[public-organizations-endpoint#Why the name search waits for a locale switch]]
    const draftOwner = useRef<symbol | null>(null);
    const pendingVisitRef = useRef<(() => void) | null>(null);
    const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
    const cancelTimer = useCallback(() => {
        if (timerRef.current !== null) {
            clearTimeout(timerRef.current);
            timerRef.current = null;
        }
    }, []);

    const cancelPendingVisit = useCallback(() => {
        cancelTimer();
        pendingVisitRef.current = null;
        draftOwner.current = null;
    }, [cancelTimer]);

    const discardOwnedDraft = useCallback(
        (owner: symbol | null) => {
            if (draftOwner.current !== owner) return;
            cancelPendingVisit();
            setDraft(null);
        },
        [cancelPendingVisit],
    );

    const scheduleVisit = useCallback(() => {
        cancelTimer();
        timerRef.current = setTimeout(() => {
            timerRef.current = null;
            const visit = pendingVisitRef.current;
            pendingVisitRef.current = null;
            visit?.();
        }, debounceMs);
    }, [cancelTimer, debounceMs]);

    useEffect(() => {
        if (!paused && pendingVisitRef.current) scheduleVisit();
        return cancelTimer;
    }, [paused, cancelTimer, scheduleVisit]);

    // @lat: [[query-parameter-navigation-carry#The cleared-on-purpose signal]]
    const writeSearchParams = useCallback(
        (params: URLSearchParams, term: string) => {
            const trimmed = term.trim();
            if (trimmed) {
                params.set(param, trimmed);
            } else {
                setQueryParamCleared(params, param);
            }
            legacyAliases.forEach((alias) => {
                if (params.has(alias)) {
                    setQueryParamCleared(params, alias);
                } else {
                    params.delete(alias);
                }
            });
        },
        [param, legacyAliases],
    );

    const onChange = useCallback(
        (term: string) => {
            const owner = Symbol();
            draftOwner.current = owner;
            setDraft(term);
            const restoreSearch = discardDraftOnFailure ? () => discardOwnedDraft(owner) : undefined;
            pendingVisitRef.current = () =>
                navigateWithParams(
                    (params) => {
                        writeSearchParams(params, term);
                        updateParams?.(params);
                    },
                    { only, resetParams, reset, errorTitle, onCancel: restoreSearch, onNetworkError: restoreSearch },
                );
            if (!paused) scheduleVisit();
        },
        [
            writeSearchParams,
            updateParams,
            only,
            resetParams,
            reset,
            errorTitle,
            paused,
            scheduleVisit,
            discardDraftOnFailure,
            discardOwnedDraft,
        ],
    );

    const applyDraftToParams = (params: URLSearchParams) => {
        cancelPendingVisit();
        if (draft === null) return;

        const owner = Symbol();
        draftOwner.current = owner;
        writeSearchParams(params, draft);
        return () => discardOwnedDraft(owner);
    };

    const discardQueuedDraft = useCallback(() => {
        if (pendingVisitRef.current) discardOwnedDraft(draftOwner.current);
    }, [discardOwnedDraft]);

    return { value, onChange, applyDraftToParams, discardQueuedDraft };
};
