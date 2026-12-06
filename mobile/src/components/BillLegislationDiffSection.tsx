import React, { useCallback, useEffect, useRef, useState } from "react";
import { Platform, Text, View } from "react-native";
import { FileDiff } from "lucide-react-native";

import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import { formatLawTarget, isBillDiffFresh } from "../../../app/frontend/sway_utils/legislationDiff";
import { apiClient } from "../api/client";
import { ApiRequestError } from "../api/errors";
import { Routes } from "../api/routes";
import { useTheme } from "../theme/ThemeProvider";
import { swayTokens } from "../theme/tokens";
import type { BillDiff, BillDiffSummary } from "../types/bill";
import { LegislationDiffSheet } from "./LegislationDiffSheet";
import { Card } from "./ui/Card";
import { Pressable } from "./ui/Pressable";

export interface BillLegislationDiffSectionProps {
    billId: number;
    billTitle?: string;
    summary: BillDiffSummary | null | undefined;
    swayLocaleName?: string | null;
}

const MIN_TOUCH_HEIGHT = Platform.select({ ios: 44, android: 48 }) ?? 44;

export const BillLegislationDiffSection: React.FC<BillLegislationDiffSectionProps> = ({
    billId,
    billTitle,
    summary,
    swayLocaleName,
}) => {
    const { colorScheme } = useTheme();
    const t = swayTokens[colorScheme];

    const [openForBillId, setOpenForBillId] = useState<number | null>(null);
    const [diff, setDiff] = useState<BillDiff | null>(null);
    const [loadedBillId, setLoadedBillId] = useState<number | null>(null);
    const [loading, setLoading] = useState(false);
    const [loadError, setLoadError] = useState(false);
    const latestRequest = useRef(0);
    const abortRef = useRef<AbortController | null>(null);

    const isOpen = openForBillId === billId;
    const loadedDiff = loadedBillId === billId ? diff : null;
    const isFresh = isBillDiffFresh(loadedDiff, summary);
    const visibleDiff = loadError ? null : loading && !isFresh ? null : loadedDiff;

    useEffect(() => {
        abortRef.current?.abort();
        abortRef.current = null;
        latestRequest.current += 1;
        setLoading(false);
        setLoadError(false);

        return () => {
            abortRef.current?.abort();
            abortRef.current = null;
            latestRequest.current += 1;
        };
    }, [billId]);

    const fetchDiff = useCallback(async () => {
        abortRef.current?.abort();
        const controller = new AbortController();
        abortRef.current = controller;
        const req = ++latestRequest.current;
        setLoading(true);
        setLoadError(false);
        try {
            const response = await apiClient.get<BillDiff | null>(Routes.billDiff(billId), {
                signal: controller.signal,
            });
            if (controller.signal.aborted || req !== latestRequest.current) return;
            if (!response) {
                setDiff(null);
                setLoadedBillId(null);
                setLoadError(true);
                return;
            }
            setDiff(response);
            setLoadedBillId(billId);
        } catch (e: unknown) {
            if (
                controller.signal.aborted ||
                req !== latestRequest.current ||
                (e instanceof ApiRequestError && e.code === "aborted")
            ) {
                return;
            }
            setLoadError(true);
        } finally {
            if (req === latestRequest.current) {
                setLoading(false);
            }
        }
    }, [billId]);

    const handleOpen = useCallback(() => {
        setOpenForBillId(billId);
        if (loadedBillId !== billId || !diff || !isFresh) {
            void fetchDiff();
        }
    }, [billId, diff, fetchDiff, isFresh, loadedBillId]);

    if (!summary || summary.sections_modified === 0) {
        return null;
    }

    return (
        <>
            <Card testID="mobile-bill-legislation-diff-section">
                <View className="gap-3">
                    <View className="gap-1">
                        <Text className="text-base font-open-sans-bold" style={{ color: t.foreground }}>
                            {PARITY_COPY.bill.legislationDiff.heading}
                        </Text>
                        <View className="flex-row flex-wrap items-center gap-2">
                            <Text className="text-xs font-open-sans" style={{ color: t.mutedForeground }}>
                                {`${PARITY_COPY.bill.legislationDiff.sectionsAmended(summary.sections_modified)} against ${formatLawTarget(summary.target, swayLocaleName)}`}
                            </Text>
                            {summary.total_additions > 0 || summary.total_deletions > 0 ? (
                                <View className="flex-row items-center gap-1.5">
                                    <Text className="font-mono text-xs font-semibold" style={{ color: t.success }}>
                                        {`+${summary.total_additions}`}
                                    </Text>
                                    <Text className="font-mono text-xs font-semibold" style={{ color: t.destructive }}>
                                        {`-${summary.total_deletions}`}
                                    </Text>
                                </View>
                            ) : null}
                        </View>
                    </View>

                    <Pressable
                        testID="mobile-bill-legislation-diff-open"
                        variant="outline"
                        onPress={handleOpen}
                        accessibilityLabel={PARITY_COPY.bill.legislationDiff.viewButton}
                        style={{ minHeight: MIN_TOUCH_HEIGHT }}
                    >
                        <View className="flex-row items-center justify-center gap-2">
                            <FileDiff size={16} color={t.foreground} />
                            <Text className="text-sm font-open-sans-semibold" style={{ color: t.foreground }}>
                                {PARITY_COPY.bill.legislationDiff.viewButton}
                            </Text>
                        </View>
                    </Pressable>
                </View>
            </Card>

            <LegislationDiffSheet
                visible={isOpen}
                onClose={() => setOpenForBillId(null)}
                summary={summary}
                diff={visibleDiff}
                loading={loading}
                loadError={loadError}
                onRetry={() => void fetchDiff()}
                billTitle={billTitle}
                swayLocaleName={swayLocaleName}
            />
        </>
    );
};

export default BillLegislationDiffSection;
