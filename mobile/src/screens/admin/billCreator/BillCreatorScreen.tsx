// @lat: [[mobile-bill-creator#The bill creator screen]]
import React, { useState } from "react";
import { ActivityIndicator, RefreshControl, ScrollView, useWindowDimensions, View } from "react-native";
import { Text } from "../../../components/ui/Text";
import type { NativeStackScreenProps } from "@react-navigation/native-stack";

import BillCreatorSwayLocalePicker from "../../../components/admin/billCreator/BillCreatorSwayLocalePicker";
import { EmptyState } from "../../../components/ui/EmptyState";
import { NativePressable } from "../../../components/ui/NativePressable";
import { useThemeStyles } from "../../../theme/useThemeStyles";
import * as Haptics from "expo-haptics";
import {
    BILL_CREATOR_TABS,
    useBillCreator,
    type BillCreatorTab,
    type BillCreatorTabProps,
} from "../../../hooks/admin/useBillCreator";
import type { AdminStackParamList } from "../../../navigation/types";
import CreatorTab from "./tabs/CreatorTab";
import PipelineTab from "./tabs/PipelineTab";
import PositionsTab from "./tabs/PositionsTab";
import ScheduleTab from "./tabs/ScheduleTab";
import SummaryTab from "./tabs/SummaryTab";

type Props = Pick<NativeStackScreenProps<AdminStackParamList, "AdminBillCreator">, "route">;

const TAB_LABELS: Record<BillCreatorTab, string> = {
    creator: "Creator",
    schedule: "Schedule",
    pipeline: "Pipeline",
    summary: "Summary",
    positions: "Positions",
};

const TAB_COMPONENTS: Record<BillCreatorTab, React.ComponentType<BillCreatorTabProps>> = {
    creator: CreatorTab,
    schedule: ScheduleTab,
    pipeline: PipelineTab,
    summary: SummaryTab,
    positions: PositionsTab,
};

export default function BillCreatorScreen({ route }: Props) {
    const { colors, fonts } = useThemeStyles();
    const { width, fontScale } = useWindowDimensions();
    const tabWidth = (width - 56) / fontScale >= 5 * 88 ? "18%" : "30%";
    const { billId, fromPipelineRuns } = route.params;
    const [tab, setTab] = useState<BillCreatorTab>(fromPipelineRuns ? "pipeline" : "creator");
    const [draftRevisionId, setDraftRevisionId] = useState<number | null>(null);
    const { data, error, loading, refresh } = useBillCreator(
        billId,
        tab,
        tab === "summary" && draftRevisionId !== null ? { draft_revision_id: draftRevisionId } : undefined,
    );
    const creatingBill = billId === null && tab === "creator";
    const [pulling, setPulling] = useState(false);
    const TabComponent = TAB_COMPONENTS[tab];
    const newTitle = fromPipelineRuns && tab === "pipeline" ? "New pipeline" : "New bill";

    const pullToRefresh = async () => {
        setPulling(true);
        await refresh();
        setPulling(false);
    };

    return (
        <ScrollView
            testID="admin-bill-creator-screen"
            className="flex-1 bg-dominant-light dark:bg-dominant-dark"
            contentContainerStyle={{ paddingBottom: 32 }}
            contentInsetAdjustmentBehavior="automatic"
            automaticallyAdjustKeyboardInsets
            keyboardDismissMode="on-drag"
            keyboardShouldPersistTaps="handled"
            refreshControl={
                <RefreshControl
                    refreshing={pulling}
                    onRefresh={() => {
                        void pullToRefresh();
                    }}
                    accessibilityLabel="Pull to refresh the bill"
                />
            }
        >
            <View className="px-4 pt-4 pb-4 gap-1">
                <Text
                    accessibilityRole="header"
                    className="text-xl font-heading text-foreground-light dark:text-foreground-dark"
                >
                    {billId === null ? newTitle : (data?.bill?.external_id ?? "Bill Creator")}
                </Text>
                {billId !== null && data?.bill?.title ? (
                    <Text className="text-sm font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                        {data.bill.title}
                    </Text>
                ) : null}
            </View>
            <View className="px-4 pb-4">
                <BillCreatorSwayLocalePicker
                    billId={billId}
                    billSwayLocaleId={billId === null ? null : data?.bill?.sway_locale_id}
                />
            </View>
            <View
                testID="admin-bill-creator-tabs"
                accessibilityRole="tablist"
                accessibilityLabel="Bill creator tabs"
                style={{
                    flexDirection: "row",
                    flexWrap: "wrap",
                    backgroundColor: colors.surface2,
                    marginHorizontal: 16,
                    marginBottom: 20,
                    padding: 4,
                    gap: 4,
                    borderRadius: 12,
                }}
            >
                {BILL_CREATOR_TABS.map((key, index) => {
                    const selected = tab === key;
                    return (
                        <NativePressable
                            key={key}
                            testID={`admin-bill-creator-tabs-segment-${index}`}
                            accessibilityRole="tab"
                            accessibilityLabel={TAB_LABELS[key]}
                            accessibilityState={{ selected }}
                            onPress={() => {
                                void Haptics.selectionAsync().catch(() => undefined);
                                setTab(key);
                            }}
                            className="active:opacity-70"
                            style={{
                                flexBasis: tabWidth,
                                minWidth: Math.min(84 * fontScale, width - 40),
                                flexGrow: 1,
                                flexShrink: 1,
                                minHeight: 48,
                                padding: 6,
                                justifyContent: "center",
                                borderRadius: 9,
                                backgroundColor: selected ? colors.primary : "transparent",
                            }}
                        >
                            <Text
                                style={{
                                    textAlign: "center",
                                    fontFamily: fonts.emphasis,
                                    fontSize: 15,
                                    color: selected ? colors.primaryForeground : colors.foreground,
                                }}
                            >
                                {TAB_LABELS[key]}
                            </Text>
                        </NativePressable>
                    );
                })}
            </View>
            {error ? (
                <EmptyState title={error.message} testID="admin-bill-creator-error" />
            ) : data === null || (creatingBill && loading && !pulling) ? (
                <ActivityIndicator testID="admin-bill-creator-loading" className="py-12" />
            ) : null}
            {data && (creatingBill || !error) ? (
                <TabComponent
                    billId={billId}
                    data={data}
                    refresh={refresh}
                    refreshing={loading}
                    onReviewDraft={setDraftRevisionId}
                />
            ) : null}
        </ScrollView>
    );
}
