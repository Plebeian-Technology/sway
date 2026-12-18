import { useOptionalBootstrap } from "../useBootstrap";

// @lat: [[mobile-bill-creator#Switching Sway locales]]
export function useBillCreatorSwayLocaleId() {
    const context = useOptionalBootstrap();
    return context?.selectedSwayLocaleId ?? context?.bootstrap?.locale?.id ?? null;
}
