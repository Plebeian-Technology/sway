// @lat: [[mobile-bill-creator#Sections#The run selector section]]
import React, { useState } from "react";
import { Check, ChevronDown, ChevronUp } from "lucide-react-native";
import { useThemeStyles } from "../../../theme/useThemeStyles";
import { View } from "react-native";
import { Text } from "../../ui/Text";

import { exactTime, parseTime, relativeTime } from "../../../utils/runTime";
import { NativePressable } from "../../ui/NativePressable";

export interface RecentPipelineRun {
    id: number;
    status: string | null;
    kind: "single" | "all_bills";
    bill_external_id: string | null;
    created_at: string | null;
    completed_at: string | null;
}

interface RunSelectorSectionProps {
    runs: RecentPipelineRun[];
    currentRunId: number | null;
    pinned: boolean;
    onPick: (runId: number | null) => void;
}

const STATUS_GLYPHS: Record<string, string> = {
    succeeded: "✓ succeeded",
    completed: "✓ completed",
    failed: "✗ failed",
    partial: "◑ partial",
    cancelled: "⊘ cancelled",
    queued: "queued",
    running: "● running",
    fetching_bills: "Fetching bills",
    fetching_law: "Fetching law",
    extracting_text: "Extracting text",
    parsing_sections: "Parsing sections",
    generating_diffs: "Generating diffs",
    fetching_hearings: "Fetching hearings",
    cleaning_testimony: "Cleaning testimony",
    summarizing: "Summarizing",
    awaiting_summary_batch: "Awaiting summary batch",
};

const labelText = "text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark";
const mutedText = "text-sm font-open-sans text-muted-foreground-light dark:text-muted-foreground-dark";

const runLabel = (run: RecentPipelineRun) => {
    const completed = run.status === "failed" ? parseTime(run.completed_at) : null;
    const age = completed ? ` ${relativeTime(completed)}` : "";
    const status = (STATUS_GLYPHS[run.status ?? ""] ?? run.status ?? "—") + age;
    const scope = run.kind === "single" ? (run.bill_external_id ?? "single bill") : "all bills";
    const when = exactTime(run.created_at);
    return `Run #${run.id} · ${status} · ${scope}${when ? ` · ${when}` : ""}`;
};

const RunSelectorSection: React.FC<RunSelectorSectionProps> = ({ runs, currentRunId, pinned, onPick }) => {
    const [open, setOpen] = useState(false);
    const { colors } = useThemeStyles();
    const Chevron = open ? ChevronUp : ChevronDown;
    if (runs.length === 0) return null;

    const pickedRun = pinned ? runs.find((run) => run.id === currentRunId) : undefined;
    const pick = (runId: number | null) => {
        setOpen(false);
        onPick(runId);
    };

    const option = (run: RecentPipelineRun | null) => {
        const selected = run ? pinned && run.id === currentRunId : !pinned;
        const id = run?.id ?? "latest";
        return (
            <View key={id} className="mx-4 border-t border-border-light">
                <NativePressable
                    testID={`admin-run-selector-option-${id}`}
                    accessibilityRole="radio"
                    accessibilityState={{ selected, checked: selected }}
                    onPress={() => pick(run?.id ?? null)}
                    className="flex-row gap-3 items-center min-h-[48px] py-3 active:opacity-60"
                >
                    <Text className="flex-1 text-base font-open-sans text-foreground-light">
                        {run ? runLabel(run) : "Latest run (auto)"}
                    </Text>
                    {selected ? <Check size={22} color={colors.primary} /> : null}
                </NativePressable>
            </View>
        );
    };

    return (
        <View testID="admin-run-selector" className="mx-4 mt-4 rounded-[12px] bg-card-light">
            <NativePressable
                testID="admin-run-selector-toggle"
                accessibilityRole="button"
                accessibilityState={{ expanded: open }}
                onPress={() => setOpen(!open)}
                className="flex-row gap-3 items-center px-4 py-3 active:opacity-60"
            >
                <View className="flex-1 gap-1">
                    <Text className={mutedText}>Viewing run</Text>
                    <Text testID="admin-run-selector-current" className={labelText}>
                        {pickedRun ? runLabel(pickedRun) : "Latest run (auto)"}
                    </Text>
                </View>
                <Chevron size={20} color={colors.mutedForeground} />
            </NativePressable>
            {open ? (
                <View accessibilityRole="radiogroup">
                    {option(null)}
                    {runs.map(option)}
                </View>
            ) : null}
        </View>
    );
};

export default RunSelectorSection;
