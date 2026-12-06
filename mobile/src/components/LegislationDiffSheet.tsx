import React from "react";
import { Modal, Platform, ScrollView, Text, View } from "react-native";
import { SafeAreaView } from "react-native-safe-area-context";

import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import { formatLawTarget } from "../../../app/frontend/sway_utils/legislationDiff";
import { useTheme } from "../theme/ThemeProvider";
import { swayTokens } from "../theme/tokens";
import type { BillDiff, BillDiffSummary } from "../types/bill";
import { LegislationDiffViewer } from "./LegislationDiffViewer";
import { SkeletonCard } from "./SkeletonCard";
import { EmptyState } from "./ui/EmptyState";
import { Pressable } from "./ui/Pressable";

export interface LegislationDiffSheetProps {
    visible: boolean;
    onClose: () => void;
    summary: BillDiffSummary;
    diff: BillDiff | null;
    loading: boolean;
    loadError: boolean;
    onRetry: () => void;
    billTitle?: string;
    swayLocaleName?: string | null;
    showAdminStatuses?: boolean;
    testID?: string;
}

const MIN_TOUCH_HEIGHT = Platform.select({ ios: 44, android: 48 }) ?? 44;

export const LegislationDiffSheet: React.FC<LegislationDiffSheetProps> = ({
    visible,
    onClose,
    summary,
    diff,
    loading,
    loadError,
    onRetry,
    billTitle,
    swayLocaleName,
    showAdminStatuses = false,
    testID = "mobile-legislation-diff-sheet",
}) => {
    const { colorScheme } = useTheme();
    const t = swayTokens[colorScheme];
    const headerSummary = diff ?? summary;

    if (!visible) return null;

    return (
        <Modal
            testID={testID}
            visible
            animationType="slide"
            presentationStyle={Platform.OS === "ios" ? "pageSheet" : undefined}
            allowSwipeDismissal
            onRequestClose={onClose}
        >
            <SafeAreaView className="flex-1 bg-dominant-light dark:bg-dominant-dark">
                <View className="flex-row items-start justify-between gap-2 border-b border-border-light px-4 py-3 dark:border-border-dark">
                    <View className="flex-1 gap-1">
                        <Text
                            accessibilityRole="header"
                            className="text-xl font-open-sans-bold text-foreground-light dark:text-foreground-dark"
                        >
                            {PARITY_COPY.bill.legislationDiff.heading}
                        </Text>
                        {billTitle ? (
                            <Text
                                numberOfLines={1}
                                className="text-xs font-open-sans-semibold text-muted-foreground-light dark:text-muted-foreground-dark"
                            >
                                {billTitle}
                            </Text>
                        ) : null}
                        <View className="flex-row flex-wrap items-center gap-2">
                            <Text className="text-xs font-open-sans" style={{ color: t.mutedForeground }}>
                                {`${PARITY_COPY.bill.legislationDiff.sectionsAmended(headerSummary.sections_modified)} against ${formatLawTarget(headerSummary.target, swayLocaleName)}`}
                            </Text>
                            {headerSummary.total_additions > 0 || headerSummary.total_deletions > 0 ? (
                                <View className="flex-row items-center gap-1.5">
                                    <Text className="font-mono text-xs font-semibold" style={{ color: t.success }}>
                                        {`+${headerSummary.total_additions}`}
                                    </Text>
                                    <Text className="font-mono text-xs font-semibold" style={{ color: t.destructive }}>
                                        {`-${headerSummary.total_deletions}`}
                                    </Text>
                                </View>
                            ) : null}
                        </View>
                    </View>

                    <Pressable
                        testID={`${testID}-close`}
                        variant="ghost"
                        onPress={onClose}
                        accessibilityLabel={PARITY_COPY.bill.legislationDiff.close}
                        style={{ minHeight: MIN_TOUCH_HEIGHT }}
                    >
                        <Text className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                            {PARITY_COPY.bill.legislationDiff.close}
                        </Text>
                    </Pressable>
                </View>

                <ScrollView
                    testID={`${testID}-body`}
                    contentContainerStyle={{ padding: 16, gap: 12, paddingBottom: 32 }}
                >
                    {loading && !diff ? (
                        <View
                            testID={`${testID}-loading`}
                            accessibilityLiveRegion="polite"
                            accessibilityLabel={PARITY_COPY.bill.legislationDiff.loading}
                            className="gap-3"
                        >
                            <SkeletonCard heightClass="h-24" testID={`${testID}-loading-1`} />
                            <SkeletonCard heightClass="h-24" testID={`${testID}-loading-2`} />
                            <Text className="text-center text-sm font-open-sans" style={{ color: t.mutedForeground }}>
                                {PARITY_COPY.bill.legislationDiff.loading}
                            </Text>
                        </View>
                    ) : !loading && (loadError || !diff) ? (
                        <View testID={`${testID}-error`} accessibilityRole="alert">
                            <EmptyState
                                title={PARITY_COPY.bill.legislationDiff.loadError}
                                ctaLabel={PARITY_COPY.bill.legislationDiff.retry}
                                onCtaPress={onRetry}
                            />
                        </View>
                    ) : diff ? (
                        <LegislationDiffViewer
                            diff={diff}
                            swayLocaleName={swayLocaleName}
                            showAdminStatuses={showAdminStatuses}
                            hideSummaryCount
                        />
                    ) : null}
                </ScrollView>
            </SafeAreaView>
        </Modal>
    );
};

export default LegislationDiffSheet;
