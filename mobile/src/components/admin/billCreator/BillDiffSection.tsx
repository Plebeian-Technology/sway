import React, { useCallback, useEffect, useRef, useState } from "react";
import { Platform, Text, View } from "react-native";
import { FileDiff } from "lucide-react-native";

import { PARITY_COPY } from "../../../../../app/frontend/sway_constants/parityCopy";
import {
    formatLawTarget,
    isBillDiffFresh,
    resolveBillLocaleName,
} from "../../../../../app/frontend/sway_utils/legislationDiff";
import { apiClient } from "../../../api/client";
import { ApiRequestError } from "../../../api/errors";
import { Routes } from "../../../api/routes";
import type { BillCreatorTabProps } from "../../../hooks/admin/useBillCreator";
import { useBootstrap } from "../../../hooks/useBootstrap";
import { useTheme } from "../../../theme/ThemeProvider";
import { swayTokens } from "../../../theme/tokens";
import type { BillDiff, BillDiffSummary } from "../../../types/bill";
import { LegislationDiffSheet } from "../../LegislationDiffSheet";
import { Pressable } from "../../ui/Pressable";

interface AdminBillDiffResponse {
    bill_diff?: BillDiff | null;
}

const MIN_TOUCH_HEIGHT = Platform.select({ ios: 44, android: 48 }) ?? 44;
const labelText = "text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark";
const mutedText = "text-xs font-open-sans text-muted-foreground-light dark:text-muted-foreground-dark";

const BillDiffSection: React.FC<BillCreatorTabProps> = ({ billId, data }) => {
    const { colorScheme } = useTheme();
    const t = swayTokens[colorScheme];
    const { bootstrap } = useBootstrap();

    const summary = (data.bill_diff_summary ?? null) as BillDiffSummary | null;
    const billTitle = (data.bill as { title?: string } | undefined)?.title;
    const swayLocaleName = resolveBillLocaleName(
        (data.bill as { sway_locale_id?: number | null } | undefined)?.sway_locale_id,
        bootstrap?.sway_locales,
        bootstrap?.locale,
    );
    const [openForBillId, setOpenForBillId] = useState<number | null>(null);
    const [diff, setDiff] = useState<BillDiff | null>(null);
    const [loadedBillId, setLoadedBillId] = useState<number | null>(null);
    const [loading, setLoading] = useState(false);
    const [loadError, setLoadError] = useState(false);
    const latestRequest = useRef(0);
    const abortRef = useRef<AbortController | null>(null);

    const isOpen = billId !== null && openForBillId === billId;
    const loadedDiff = billId !== null && loadedBillId === billId ? diff : null;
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
        if (billId === null) return;
        abortRef.current?.abort();
        const controller = new AbortController();
        abortRef.current = controller;
        const req = ++latestRequest.current;
        setLoading(true);
        setLoadError(false);
        try {
            const response = await apiClient.get<AdminBillDiffResponse | null>(
                Routes.adminBillCreatorBillDiff(billId),
                {
                    signal: controller.signal,
                },
            );
            if (controller.signal.aborted || req !== latestRequest.current) return;
            const nextDiff = response?.bill_diff ?? null;
            if (!nextDiff) {
                setDiff(null);
                setLoadedBillId(null);
                setLoadError(true);
                return;
            }
            setDiff(nextDiff);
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
        if (billId === null) return;
        setOpenForBillId(billId);
        void fetchDiff();
    }, [billId, fetchDiff]);

    if (billId === null) {
        return null;
    }

    if (!summary) {
        return (
            <View testID="mobile-admin-bill-diff-empty" className="mt-6 gap-1 px-4">
                <Text className={labelText}>{PARITY_COPY.bill.legislationDiff.heading}</Text>
                <Text className={mutedText}>
                    No diff file is available for this bill yet. Run Generate diffs in the Pipeline tab to build one.
                </Text>
            </View>
        );
    }

    const secondaryParts: string[] = [];
    if (summary.sections_referenced > 0) secondaryParts.push(`${summary.sections_referenced} referenced`);
    if (summary.sections_not_found > 0) secondaryParts.push(`${summary.sections_not_found} not found`);
    if (summary.sections_failed > 0) secondaryParts.push(`${summary.sections_failed} failed`);

    return (
        <>
            <View testID="mobile-admin-bill-diff-section" className="mt-6 gap-2.5 px-4">
                <Text className={labelText}>{PARITY_COPY.bill.legislationDiff.heading}</Text>
                <View className="gap-1">
                    <Text className="text-sm font-open-sans" style={{ color: t.foreground }}>
                        {`${PARITY_COPY.bill.legislationDiff.sectionsAmended(summary.sections_modified)} against ${formatLawTarget(summary.target, swayLocaleName)}`}
                    </Text>
                    <View className="flex-row flex-wrap items-center gap-2">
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
                        {secondaryParts.length > 0 ? (
                            <Text className={mutedText}>{secondaryParts.join(" · ")}</Text>
                        ) : null}
                    </View>
                </View>

                <View className="flex-row">
                    <Pressable
                        testID="mobile-admin-bill-diff-open"
                        variant="outline"
                        onPress={handleOpen}
                        accessibilityLabel={PARITY_COPY.bill.legislationDiff.adminViewButton}
                        style={{ minHeight: MIN_TOUCH_HEIGHT }}
                    >
                        <View className="flex-row items-center gap-2">
                            <FileDiff size={16} color={t.foreground} />
                            <Text className={labelText}>{PARITY_COPY.bill.legislationDiff.adminViewButton}</Text>
                        </View>
                    </Pressable>
                </View>
            </View>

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
                showAdminStatuses
                testID="mobile-admin-legislation-diff-sheet"
            />
        </>
    );
};

export default BillDiffSection;
