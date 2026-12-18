// @lat: [[mobile-bill-creator#Sections#The pipeline stages section]]
import React, { useState } from "react";
import { Check } from "lucide-react-native";
import { useThemeStyles } from "../../../theme/useThemeStyles";
import { Switch, View } from "react-native";
import { Text } from "../../ui/Text";

import { Routes } from "../../../api/routes";
import type { BillCreatorTabProps } from "../../../hooks/admin/useBillCreator";
import { useAdminMutation } from "../../../hooks/admin/useAdminMutation";
import { usePipelinePreview, type PipelinePreview } from "../../../hooks/admin/usePipelinePreview";
import { useBootstrap } from "../../../state/BootstrapContext";
import { NativePressable } from "../../ui/NativePressable";
import { Pressable } from "../../ui/Pressable";

const STAGES = [
    { key: "fetch-bills", label: "Fetch bills", subtext: "Downloads bill details and available PDFs" },
    { key: "fetch-law", label: "Fetch law", subtext: "Downloads/refreshes statutory law corpus (network)" },
    {
        key: "extract-text",
        label: "Extract text",
        subtext: "Runs OCR (tesseract) on the downloaded PDFs — this is the slow one you're watching",
    },
    {
        key: "parse-sections",
        label: "Parse sections",
        subtext:
            "Takes the OCR'd text and splits it into structured sections (§ 4-101, etc.) using fuzzy matching — pure CPU on already-extracted text",
    },
    {
        key: "generate-diffs",
        label: "Generate diffs",
        subtext: "Computes added/removed/modified text between current bill and prior law",
    },
    { key: "fetch-hearings", label: "Fetch hearings", subtext: "Checks for hearing dates and available testimony" },
    {
        key: "clean-testimony",
        label: "Process testimony",
        subtext:
            "Clean, repair, split, group, classify (speaker + stance), and extract organization entities from fetched hearing testimony",
    },
    {
        key: "summarize-bill",
        label: "Summarize bill",
        subtext: "Generate a summary only for bills without a published summary or a saved draft.",
    },
] as const;

export const ALL_STAGE_KEYS: string[] = STAGES.map((s) => s.key);

const DEFAULT_STAGE_KEYS: string[] = ALL_STAGE_KEYS.filter((key) => key !== "summarize-bill");

const REDUCED_WHEN_AUTO_INCLUDED = [
    "fetch-bills",
    "extract-text",
    "parse-sections",
    "generate-diffs",
    "fetch-hearings",
    "clean-testimony",
    "summarize-bill",
];

const titleize = (text: string) =>
    text
        .toLowerCase()
        .split(" ")
        .filter(Boolean)
        .map((word) => word[0].toUpperCase() + word.slice(1))
        .join(" ");

const stageName = (key: string) => STAGES.find((s) => s.key === key)?.label ?? key;

const mutedText = "text-sm font-open-sans text-muted-foreground-light dark:text-muted-foreground-dark";
const labelText = "text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark";
const errorText = "text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark";

export default function PipelineStagesSection({ billId, data, refresh }: BillCreatorTabProps) {
    const { colors } = useThemeStyles();
    const { bootstrap, selectedSwayLocaleId } = useBootstrap();
    const rawBillLocaleId = data.bill?.sway_locale_id;
    const billLocaleId = billId != null && typeof rawBillLocaleId === "number" ? rawBillLocaleId : undefined;
    const targetLocaleId = billLocaleId ?? selectedSwayLocaleId ?? bootstrap?.locale?.id ?? null;
    const locale =
        bootstrap?.sway_locales?.find((item) => item.id === targetLocaleId) ??
        (bootstrap?.locale?.id === targetLocaleId ? bootstrap.locale : null);
    const override = selectedSwayLocaleId != null && selectedSwayLocaleId !== billLocaleId ? billLocaleId : undefined;
    const [selectedStages, setSelectedStages] = useState<string[]>(
        () => (data.selected_stages as string[] | undefined) ?? DEFAULT_STAGE_KEYS,
    );
    const [downloadMissingAssets, setDownloadMissingAssets] = useState(data.download_missing_assets !== false);
    const [queued, setQueued] = useState(false);
    const { preview, load } = usePipelinePreview(billId, (data.pipeline_preview ?? null) as PipelinePreview | null);
    const { run, loading, errorMessage, fieldErrors } = useAdminMutation<unknown>(
        "post",
        Routes.adminRunPipeline(override),
    );

    const changeSelection = (stages: string[], dma: boolean) => {
        setSelectedStages(stages);
        setDownloadMissingAssets(dma);
        setQueued(false);
        void load(stages, dma);
    };

    const toggleStage = (key: string) =>
        changeSelection(
            selectedStages.includes(key) ? selectedStages.filter((s) => s !== key) : [...selectedStages, key],
            downloadMissingAssets,
        );

    const selectedCount = STAGES.filter((s) => selectedStages.includes(s.key)).length;
    const bothFetchesSelected = selectedStages.includes("fetch-bills") && selectedStages.includes("fetch-hearings");
    const downloadMissingAssetsHint = bothFetchesSelected
        ? "Both fetch stages are checked — there is nothing to backfill."
        : "Run earlier stages if required data is missing. With this off, bills missing prerequisites will fail.";
    const hasSelection = selectedStages.length > 0;
    const reducedAutoIncluded = (preview?.stages_auto_included ?? []).filter((stage) =>
        REDUCED_WHEN_AUTO_INCLUDED.includes(stage),
    );
    const prereqViolations = preview?.prereq_violations ?? [];
    const pipelineError = typeof fieldErrors?.pipeline === "string" ? fieldErrors.pipeline : errorMessage;
    const billExternalId = data.bill?.external_id;

    const startRun = async () => {
        setQueued(false);
        const response = await run({
            stages: selectedStages,
            bill_id: billId,
            sway_locale_id: targetLocaleId,
            download_missing_assets: downloadMissingAssets,
        });
        if (response === undefined) return;
        setQueued(true);
        await refresh();
    };

    return (
        <View testID="admin-pipeline-stages" className="px-4 mt-6">
            <View className="flex-row flex-wrap items-center justify-between gap-2">
                <Text accessibilityRole="header" className="text-lg font-heading text-foreground-light">
                    Stages to run
                </Text>
                <Text className={mutedText}>
                    {selectedCount} of {STAGES.length} selected
                </Text>
            </View>
            <View className="mt-3 rounded-[12px] bg-card-light overflow-hidden">
                <View className="flex-row flex-wrap justify-between">
                    <Pressable
                        testID="admin-pipeline-select-all"
                        variant="ghost"
                        className="min-h-[48px]"
                        disabled={selectedCount === STAGES.length}
                        onPress={() => changeSelection(ALL_STAGE_KEYS, downloadMissingAssets)}
                    >
                        <Text className="text-base font-open-sans-semibold text-accent-light">Select all</Text>
                    </Pressable>
                    <Pressable
                        testID="admin-pipeline-clear-all"
                        variant="ghost"
                        className="min-h-[48px]"
                        disabled={selectedCount === 0}
                        onPress={() => changeSelection([], downloadMissingAssets)}
                    >
                        <Text className="text-base font-open-sans-semibold text-accent-light">Clear all</Text>
                    </Pressable>
                </View>
                {STAGES.map((stage) => {
                    const checked = selectedStages.includes(stage.key);
                    return (
                        <View key={stage.key} className="mx-4 border-t border-border-light">
                            <NativePressable
                                testID={`admin-pipeline-stage-${stage.key}`}
                                accessibilityRole="checkbox"
                                accessibilityState={{ checked }}
                                accessibilityLabel={stage.label}
                                accessibilityHint={stage.subtext}
                                onPress={() => toggleStage(stage.key)}
                                className="flex-row gap-3 items-start min-h-[48px] py-3 active:opacity-60"
                            >
                                <View className="flex-1 gap-1">
                                    <Text className={labelText}>{stage.label}</Text>
                                    <Text className={mutedText}>{stage.subtext}</Text>
                                </View>
                                <View
                                    className={`h-6 w-6 rounded-full items-center justify-center ${checked ? "bg-accent-light" : "border border-accent-light"}`}
                                >
                                    {checked ? (
                                        <Check size={16} strokeWidth={3} color={colors.primaryForeground} />
                                    ) : null}
                                </View>
                            </NativePressable>
                        </View>
                    );
                })}
            </View>
            {preview?.confirmation_required ? (
                <View testID="admin-pipeline-auto-include" className="mt-3">
                    <Text className={labelText}>Also required</Text>
                    <Text className={mutedText}>
                        These stages will run automatically because your selection depends on them:
                    </Text>
                    <Text testID="admin-pipeline-auto-included" className={labelText}>
                        {preview.stages_auto_included.map(stageName).join(", ")}
                    </Text>
                    {reducedAutoIncluded.length > 0 ? (
                        <Text testID="admin-pipeline-auto-include-reduced-note" className={`mt-2 ${mutedText}`}>
                            {reducedAutoIncluded.map(stageName).join(", ")}{" "}
                            {reducedAutoIncluded.length === 1 ? "runs" : "run"} in reduced form — only filling in what
                            is missing, never redoing work already done.
                            {reducedAutoIncluded.includes("fetch-bills")
                                ? " Fetch bills only checks bills already in this run."
                                : ""}{" "}
                            Tick a stage yourself to run it in full.
                        </Text>
                    ) : null}
                </View>
            ) : null}
            {!downloadMissingAssets && prereqViolations.length > 0 ? (
                <View testID="admin-pipeline-prereq-warning" className="mt-3">
                    <Text className={errorText}>Bills will fail without their prerequisites</Text>
                    {prereqViolations.map((v, i) => (
                        <Text key={`${v.stage}-${v.prerequisite}-${i}`} className={mutedText}>
                            {`${v.bill_count} bills will FAIL ${stageName(v.stage)} because they have no ${v.missing_artifact} — enable Download missing assets or check ${stageName(v.prerequisite)}`}
                        </Text>
                    ))}
                </View>
            ) : null}
            <NativePressable
                testID="admin-pipeline-download-missing-assets"
                accessibilityRole="switch"
                accessibilityLabel="Download missing assets"
                accessibilityHint={downloadMissingAssetsHint}
                accessibilityState={{
                    disabled: bothFetchesSelected,
                    checked: bothFetchesSelected || downloadMissingAssets,
                }}
                disabled={bothFetchesSelected}
                onPress={() => changeSelection(selectedStages, !downloadMissingAssets)}
                className="mt-3 flex-row gap-3 items-center bg-card-light rounded-[12px] px-4 py-3 active:opacity-60"
            >
                <View className="flex-1 gap-1">
                    <Text className={labelText}>Download missing assets</Text>
                    <Text className={mutedText}>{downloadMissingAssetsHint}</Text>
                </View>
                <Switch
                    testID="admin-pipeline-download-missing-assets-switch"
                    accessible={false}
                    accessibilityElementsHidden
                    importantForAccessibility="no-hide-descendants"
                    onValueChange={(value) => changeSelection(selectedStages, value)}
                    disabled={bothFetchesSelected}
                    value={bothFetchesSelected || downloadMissingAssets}
                    trackColor={{ true: colors.primary }}
                />
            </NativePressable>
            {pipelineError ? (
                <Text testID="admin-pipeline-error" className={`mt-3 ${errorText}`}>
                    {pipelineError}
                </Text>
            ) : null}
            {queued ? (
                <Text testID="admin-pipeline-queued" className={`mt-3 ${labelText}`}>
                    Pipeline run queued.
                </Text>
            ) : null}
            <Pressable
                testID="admin-pipeline-run"
                variant="default"
                size="lg"
                accessibilityState={{ busy: loading }}
                className="mt-3"
                disabled={!hasSelection || loading || (billId === null && targetLocaleId === null)}
                onPress={() => void startRun()}
            >
                <Text className="text-center text-base font-open-sans-semibold text-primary-foreground-light dark:text-primary-foreground-dark">
                    Run pipeline for {billId === null ? "all bills" : `bill ${billExternalId ?? ""}`}
                    {locale?.city ? ` in ${titleize(locale.city)}` : ""}
                </Text>
            </Pressable>
            {hasSelection ? null : <Text className={`mt-1 ${mutedText}`}>Pick at least one stage to run.</Text>}
        </View>
    );
}
