import React, { useState } from "react";
import { ActivityIndicator, RefreshControl, ScrollView, StyleSheet, View } from "react-native";
import { useNavigation } from "@react-navigation/native";
import type { NativeStackNavigationProp } from "@react-navigation/native-stack";
import { ChevronDown, ChevronUp, Plus } from "lucide-react-native";

import BillCreatorSwayLocalePicker from "../../components/admin/billCreator/BillCreatorSwayLocalePicker";
import { EmptyState } from "../../components/ui/EmptyState";
import { NativePressable } from "../../components/ui/NativePressable";
import { Pressable } from "../../components/ui/Pressable";
import { Text } from "../../components/ui/Text";
import { useBillCreatorSwayLocaleId } from "../../hooks/admin/useBillCreatorSwayLocaleId";
import { usePipelineRuns, type PipelineRunRow } from "../../hooks/admin/usePipelineRuns";
import type { AdminStackParamList } from "../../navigation/types";
import { useThemeStyles } from "../../theme/useThemeStyles";

const NO_VALUE = "—";
const FOREGROUND = "text-foreground-light dark:text-foreground-dark";
const SECONDARY = "text-sm font-open-sans text-muted-foreground-light dark:text-muted-foreground-dark";

const STATUS_TONES: Record<string, "info" | "success" | "warning" | "destructive"> = {
    queued: "info",
    running: "info",
    fetching_bills: "info",
    fetching_law: "info",
    extracting_text: "info",
    parsing_sections: "info",
    generating_diffs: "info",
    fetching_hearings: "info",
    summarizing: "info",
    succeeded: "success",
    completed: "success",
    partial: "warning",
    cancelled: "warning",
    failed: "destructive",
};

const relativeTime = (iso: string) => {
    const seconds = Math.floor((Date.now() - new Date(iso).getTime()) / 1000);
    if (seconds < 0) return "just now";
    if (seconds < 60) return `${seconds}s ago`;
    const minutes = Math.floor(seconds / 60);
    if (minutes < 60) return `${minutes}m ago`;
    const hours = Math.floor(minutes / 60);
    if (hours < 24) return `${hours}h ago`;
    return `${Math.floor(hours / 24)}d ago`;
};

const formatTime = (iso: string | null) => (iso ? `${relativeTime(iso)} (${iso})` : NO_VALUE);

const Detail = ({ label, value }: { label: string; value: string }) => (
    <View style={styles.detail}>
        <Text className={`text-sm font-open-sans-semibold ${FOREGROUND}`} style={styles.detailLabel}>
            {label}
        </Text>
        <Text className={SECONDARY} style={styles.detailValue}>
            {value}
        </Text>
    </View>
);

interface RunRowProps {
    run: PipelineRunRow;
    separated: boolean;
}

const RunRow: React.FC<RunRowProps> = ({ run, separated }) => {
    const { colors } = useThemeStyles();
    const [expanded, setExpanded] = useState(false);
    const title = `Run #${run.id}`;
    const status = run.status
        ? run.status[0].toUpperCase() + run.status.slice(1).replaceAll("_", " ")
        : "Unknown status";
    const statusColor = colors[STATUS_TONES[run.status] ?? "mutedForeground"];
    const scope =
        run.kind === "single" ? (run.bill_external_id ? `Bill ${run.bill_external_id}` : "Single bill") : "All bills";
    const time = run.completed_at
        ? `Completed ${relativeTime(run.completed_at)}`
        : run.started_at
          ? `Started ${relativeTime(run.started_at)}`
          : null;
    const context = time ? `${scope} · ${time}` : scope;
    const showCounts = run.bills_total > 0 || run.bills_succeeded > 0 || run.bills_failed > 0;
    const countLabel = run.bills_total === 1 ? "bill" : "bills";
    const outcome = showCounts
        ? `${run.bills_succeeded} of ${run.bills_total} ${countLabel} succeeded · ${run.bills_failed} failed`
        : null;
    const Chevron = expanded ? ChevronUp : ChevronDown;

    return (
        <View
            testID={`admin-pipeline-run-${run.id}`}
            style={separated ? [styles.separator, { borderColor: colors.borderSoft }] : undefined}
        >
            <NativePressable
                accessibilityRole="button"
                accessibilityLabel={[title, status, scope, time, outcome].filter(Boolean).join(". ")}
                accessibilityState={{ expanded }}
                onPress={() => setExpanded((value) => !value)}
                style={styles.touchTarget}
            >
                {({ pressed }) => (
                    <View style={[styles.row, pressed && { backgroundColor: colors.surface2 }]}>
                        <View style={styles.rowContent}>
                            <View style={styles.rowHeadline}>
                                <Text className={`text-base font-open-sans-semibold ${FOREGROUND}`}>{title}</Text>
                                <View style={styles.status}>
                                    <View style={[styles.statusDot, { backgroundColor: statusColor }]} />
                                    <Text
                                        className="text-sm font-open-sans-semibold"
                                        style={{ color: statusColor, flexShrink: 1 }}
                                    >
                                        {status}
                                    </Text>
                                </View>
                            </View>
                            <Text className={SECONDARY}>{context}</Text>
                            {outcome ? (
                                <Text className={SECONDARY} style={styles.counts}>
                                    {outcome}
                                </Text>
                            ) : null}
                        </View>
                        <Chevron size={18} color={colors.mutedForeground} accessibilityRole="none" />
                    </View>
                )}
            </NativePressable>
            {expanded ? (
                <View
                    style={[
                        styles.details,
                        styles.separator,
                        { borderColor: colors.borderSoft, backgroundColor: colors.background },
                    ]}
                >
                    <Detail label="Bill" value={run.bill_external_id ?? NO_VALUE} />
                    <Detail label="Started" value={formatTime(run.started_at)} />
                    <Detail label="Completed" value={formatTime(run.completed_at)} />
                    <Detail
                        label="Bills (succeeded / failed / total)"
                        value={`${run.bills_succeeded} / ${run.bills_failed} / ${run.bills_total}`}
                    />
                    <Detail label="Failing stage" value={run.failing_stage ?? NO_VALUE} />
                    {run.status.includes("_") ? <Detail label="Status code" value={run.status} /> : null}
                </View>
            ) : null}
        </View>
    );
};

// @lat: [[mobile-admin-area#The pipeline runs screen]]
export default function PipelineRunsScreen() {
    const swayLocaleId = useBillCreatorSwayLocaleId();
    return <PipelineHistory key={swayLocaleId} swayLocaleId={swayLocaleId} />;
}

function PipelineHistory({ swayLocaleId }: { swayLocaleId: number | null }) {
    const navigation = useNavigation<NativeStackNavigationProp<AdminStackParamList>>();
    const { colors } = useThemeStyles();
    const { runs, loading, error, refresh } = usePipelineRuns(swayLocaleId);
    const visibleRuns = error ? null : runs;
    const reload = () => {
        void refresh();
    };

    return (
        <ScrollView
            testID="admin-pipeline-runs-screen"
            contentInsetAdjustmentBehavior="automatic"
            style={{ flex: 1, backgroundColor: colors.background }}
            contentContainerStyle={styles.content}
            refreshControl={
                <RefreshControl
                    refreshing={loading && (runs !== null || error !== null)}
                    onRefresh={reload}
                    accessibilityLabel="Pull to refresh the pipeline runs"
                />
            }
        >
            <BillCreatorSwayLocalePicker />
            {visibleRuns ? (
                <NativePressable
                    accessibilityRole="button"
                    accessibilityLabel="New pipeline"
                    accessibilityHint="Choose stages to run for all bills in the current locale."
                    onPress={() => navigation.navigate("AdminBillCreator", { billId: null, fromPipelineRuns: true })}
                    style={styles.touchTarget}
                >
                    {({ pressed }) => (
                        <View
                            style={[
                                styles.primaryAction,
                                { backgroundColor: colors.primary, opacity: pressed ? 0.94 : 1 },
                            ]}
                        >
                            <Plus size={20} color={colors.primaryForeground} accessibilityRole="none" />
                            <Text
                                className="text-base font-open-sans-semibold"
                                style={{ color: colors.primaryForeground, flexShrink: 1 }}
                            >
                                New pipeline
                            </Text>
                        </View>
                    )}
                </NativePressable>
            ) : null}
            {error ? (
                <View
                    testID="admin-pipeline-runs-error"
                    style={[styles.group, styles.error, { backgroundColor: colors.card }]}
                >
                    <Text accessibilityRole="alert" className={`text-base font-open-sans ${FOREGROUND}`}>
                        {error.message}
                    </Text>
                    <Pressable variant="ghost" disabled={loading} onPress={reload} className="min-h-12 self-start">
                        <Text className="text-base font-open-sans-semibold" style={{ color: colors.primary }}>
                            Retry
                        </Text>
                    </Pressable>
                </View>
            ) : null}
            {visibleRuns ? (
                <View style={styles.history}>
                    <Text
                        accessibilityRole="header"
                        className={`text-base font-heading ${FOREGROUND}`}
                        style={styles.heading}
                    >
                        Recent runs
                    </Text>
                    <View
                        style={[
                            styles.group,
                            {
                                backgroundColor: colors.card,
                                borderColor: colors.borderSoft,
                                borderWidth: StyleSheet.hairlineWidth,
                            },
                        ]}
                    >
                        {visibleRuns.length === 0 ? (
                            <EmptyState title="No pipeline runs yet." compact />
                        ) : (
                            visibleRuns.map((run, index) => <RunRow key={run.id} run={run} separated={index > 0} />)
                        )}
                    </View>
                </View>
            ) : loading && !error ? (
                <ActivityIndicator
                    testID="admin-pipeline-runs-loading"
                    accessibilityLabel="Loading pipeline runs"
                    color={colors.primary}
                    style={styles.loading}
                />
            ) : null}
        </ScrollView>
    );
}

const styles = StyleSheet.create({
    content: { paddingHorizontal: 16, paddingTop: 16, paddingBottom: 24, gap: 20 },
    touchTarget: { minHeight: 48 },
    primaryAction: {
        minHeight: 48,
        flexDirection: "row",
        alignItems: "center",
        justifyContent: "center",
        gap: 8,
        paddingHorizontal: 16,
        paddingVertical: 12,
        borderRadius: 12,
        borderCurve: "continuous",
    },
    history: { gap: 8 },
    heading: { paddingHorizontal: 12 },
    group: { borderRadius: 12, borderCurve: "continuous", overflow: "hidden" },
    row: {
        flexDirection: "row",
        alignItems: "center",
        gap: 12,
        paddingHorizontal: 16,
        paddingVertical: 12,
        minHeight: 48,
    },
    rowContent: { flex: 1, gap: 3 },
    rowHeadline: { flexDirection: "row", flexWrap: "wrap", alignItems: "center", columnGap: 12, rowGap: 2 },
    status: { flexDirection: "row", alignItems: "center", gap: 6, maxWidth: "100%" },
    statusDot: { width: 6, height: 6, borderRadius: 3 },
    counts: { fontVariant: ["tabular-nums"] },
    separator: { borderTopWidth: StyleSheet.hairlineWidth },
    details: { gap: 8, paddingHorizontal: 16, paddingVertical: 12 },
    detail: { flexDirection: "row", flexWrap: "wrap", columnGap: 12, rowGap: 2 },
    detailLabel: { flexBasis: 108, flexGrow: 1 },
    detailValue: { flexBasis: 168, flexGrow: 2, fontVariant: ["tabular-nums"] },
    error: { gap: 4, paddingHorizontal: 16, paddingVertical: 12 },
    loading: { paddingVertical: 32 },
});
