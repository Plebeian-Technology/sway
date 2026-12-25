import { router } from "@inertiajs/react";
import { notify } from "app/frontend/sway_utils";
import { setQueryParamCleared } from "app/frontend/sway_utils/queryParamClearedSignal";

export interface NavigateWithParamsOptions {
    only: string[];
    resetParams?: string[];
    reset?: string[];
    errorTitle: string;
    onCancel?: () => void;
    onNetworkError?: () => void;
}

export const navigateWithParams = (
    mutate: (params: URLSearchParams) => void,
    { only, resetParams = [], reset, errorTitle, onCancel, onNetworkError }: NavigateWithParamsOptions,
): void => {
    const params = new URLSearchParams(window.location.search);
    mutate(params);
    resetParams.forEach((param) => {
        if (params.has(param)) {
            setQueryParamCleared(params, param);
        }
    });
    const qs = params.toString();

    router.get(
        `${window.location.pathname}${qs ? `?${qs}` : ""}`,
        {},
        {
            preserveScroll: true,
            preserveState: true,
            only,
            ...(reset ? { reset } : {}),
            ...(onCancel ? { onCancel } : {}),
            ...(onNetworkError ? { onNetworkError } : {}),
            onError: () => notify({ level: "error", title: errorTitle }),
        },
    );
};

export { setQueryParamCleared } from "app/frontend/sway_utils/queryParamClearedSignal";
