import type { Palette } from "../theme/design";
// @lat: [[mobile-bill-surface-components-design#BillHeader]]
import { swayTokens, type SwayColorScheme } from "../theme/tokens";

const STATUS_TOKENS: Record<string, "success" | "destructive" | "warning"> = {
    passed: "success",
    failed: "destructive",
    vetoed: "destructive",
    committee: "warning",
};

export const billStatusColor = (
    status?: string | null,
    colorScheme: SwayColorScheme = "light",
    palette: Palette = swayTokens[colorScheme],
): string | null => {
    if (!status) return null;
    const token = STATUS_TOKENS[status.toLowerCase()];
    return token ? palette[token] : palette.mutedForeground;
};

export const billStatusLabel = (status: string): string => status.charAt(0).toUpperCase() + status.slice(1);
