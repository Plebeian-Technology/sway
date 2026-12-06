import React, { useMemo, useState } from "react";
import { Platform, Pressable as RNPressable, Text, useWindowDimensions, View } from "react-native";
import { ChevronDown, ChevronRight, ChevronsUpDown } from "lucide-react-native";

import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import {
    buildDiffChunks,
    buildSplitRows,
    buildUnifiedRows,
    formatLawTarget,
    type IBillDiff,
    type IBillDiffLine,
    type IBillDiffSection,
    type IInlineSpan,
} from "../../../app/frontend/sway_utils/legislationDiff";
import { useTheme } from "../theme/ThemeProvider";
import { swayTokens } from "../theme/tokens";

type DiffMode = "unified" | "split";

export interface LegislationDiffViewerProps {
    diff: IBillDiff;
    swayLocaleName?: string | null;
    showAdminStatuses?: boolean;
    defaultMode?: DiffMode;
    hideSummaryCount?: boolean;
}

const SPLIT_MIN_WIDTH = 640;
const MIN_TOUCH_HEIGHT = Platform.select({ ios: 44, android: 48 }) ?? 44;

const statusLabelFor = (status: IBillDiffSection["status"]): string | null => {
    if (status === "referenced_only") return PARITY_COPY.bill.legislationDiff.statusReferenced;
    if (status === "section_not_found") return PARITY_COPY.bill.legislationDiff.statusNotFound;
    if (status === "operation_failed") return PARITY_COPY.bill.legislationDiff.statusFailed;
    return null;
};

const statusNoteFor = (status: IBillDiffSection["status"]): string | null => {
    if (status === "referenced_only") return PARITY_COPY.bill.legislationDiff.referencedNote;
    if (status === "section_not_found") return PARITY_COPY.bill.legislationDiff.notFoundNote;
    if (status === "operation_failed") return PARITY_COPY.bill.legislationDiff.failedNote;
    return null;
};

const renderInlineSpans = (text: string, spans: IInlineSpan[] | undefined, highlightBg: string): React.ReactNode => {
    if (!spans || spans.length === 0) {
        return text.length > 0 ? text : " ";
    }
    return spans.map((span, idx) =>
        span.changed ? (
            <Text key={idx} style={{ backgroundColor: highlightBg }}>
                {span.text}
            </Text>
        ) : (
            <Text key={idx}>{span.text}</Text>
        ),
    );
};

interface DiffLinesProps {
    lines: IBillDiffLine[];
    mode: DiffMode;
}

const DiffChunkBody: React.FC<DiffLinesProps> = ({ lines, mode }) => {
    const { colorScheme } = useTheme();
    const t = swayTokens[colorScheme];

    const unifiedRows = useMemo(() => (mode === "unified" ? buildUnifiedRows(lines) : []), [lines, mode]);
    const splitRows = useMemo(() => (mode === "split" ? buildSplitRows(lines) : []), [lines, mode]);

    const addBg = `${t.success}1e`;
    const addGutterBg = `${t.success}2e`;
    const addHighlight = `${t.success}48`;
    const delBg = `${t.destructive}1e`;
    const delGutterBg = `${t.destructive}2e`;
    const delHighlight = `${t.destructive}48`;

    if (mode === "split") {
        return (
            <View>
                {splitRows.map(({ key, left, right, leftSpans, rightSpans }) => {
                    const leftDel = left?.kind === "del";
                    const rightAdd = right?.kind === "add";
                    const leftBg = left === null ? t.surface1 : leftDel ? delBg : "transparent";
                    const rightBg = right === null ? t.surface1 : rightAdd ? addBg : "transparent";

                    return (
                        <View key={key} className="flex-row" style={{ borderColor: t.borderSoft }}>
                            <View
                                className="flex-1 flex-row"
                                style={{
                                    backgroundColor: leftBg,
                                    borderRightWidth: 1,
                                    borderRightColor: t.border,
                                }}
                            >
                                <Text
                                    className="w-9 px-1.5 py-0.5 text-right font-mono text-[11px]"
                                    style={{
                                        color: leftDel ? t.destructive : t.mutedForeground,
                                        backgroundColor: leftDel ? delGutterBg : "transparent",
                                    }}
                                >
                                    {left?.old_line ?? ""}
                                </Text>
                                <Text
                                    selectable
                                    className="flex-1 px-2 py-0.5 font-mono text-xs"
                                    style={{ color: t.foreground }}
                                >
                                    {left ? (
                                        <>
                                            <Text style={{ color: leftDel ? t.destructive : t.mutedForeground }}>
                                                {leftDel ? "- " : "  "}
                                            </Text>
                                            {renderInlineSpans(left.text, leftSpans, delHighlight)}
                                        </>
                                    ) : (
                                        " "
                                    )}
                                </Text>
                            </View>

                            <View className="flex-1 flex-row" style={{ backgroundColor: rightBg }}>
                                <Text
                                    className="w-9 px-1.5 py-0.5 text-right font-mono text-[11px]"
                                    style={{
                                        color: rightAdd ? t.success : t.mutedForeground,
                                        backgroundColor: rightAdd ? addGutterBg : "transparent",
                                    }}
                                >
                                    {right?.new_line ?? ""}
                                </Text>
                                <Text
                                    selectable
                                    className="flex-1 px-2 py-0.5 font-mono text-xs"
                                    style={{ color: t.foreground }}
                                >
                                    {right ? (
                                        <>
                                            <Text style={{ color: rightAdd ? t.success : t.mutedForeground }}>
                                                {rightAdd ? "+ " : "  "}
                                            </Text>
                                            {renderInlineSpans(right.text, rightSpans, addHighlight)}
                                        </>
                                    ) : (
                                        " "
                                    )}
                                </Text>
                            </View>
                        </View>
                    );
                })}
            </View>
        );
    }

    return (
        <View>
            {unifiedRows.map(({ key, line, spans }) => {
                const isAdd = line.kind === "add";
                const isDel = line.kind === "del";
                const rowBg = isAdd ? addBg : isDel ? delBg : "transparent";
                const gutterBg = isAdd ? addGutterBg : isDel ? delGutterBg : "transparent";
                const signColor = isAdd ? t.success : isDel ? t.destructive : t.mutedForeground;
                const highlight = isAdd ? addHighlight : isDel ? delHighlight : "transparent";

                return (
                    <View key={key} className="flex-row" style={{ backgroundColor: rowBg }}>
                        <Text
                            className="w-8 px-1 py-0.5 text-right font-mono text-[11px]"
                            style={{
                                color: signColor,
                                backgroundColor: gutterBg,
                                borderRightWidth: 1,
                                borderRightColor: t.borderSoft,
                            }}
                        >
                            {line.old_line ?? ""}
                        </Text>
                        <Text
                            className="w-8 px-1 py-0.5 text-right font-mono text-[11px]"
                            style={{
                                color: signColor,
                                backgroundColor: gutterBg,
                                borderRightWidth: 1,
                                borderRightColor: t.borderSoft,
                            }}
                        >
                            {line.new_line ?? ""}
                        </Text>
                        <Text
                            selectable
                            className="flex-1 px-2 py-0.5 font-mono text-xs"
                            style={{ color: t.foreground }}
                        >
                            <Text style={{ color: signColor, fontWeight: "600" }}>
                                {isAdd ? "+ " : isDel ? "- " : "  "}
                            </Text>
                            {renderInlineSpans(line.text, spans, highlight)}
                        </Text>
                    </View>
                );
            })}
        </View>
    );
};

interface SectionBlockProps {
    section: IBillDiffSection;
    mode: DiffMode;
    expanded: boolean;
    onToggle: () => void;
    showAdminStatuses: boolean;
}

const SectionBlock: React.FC<SectionBlockProps> = ({ section, mode, expanded, onToggle, showAdminStatuses }) => {
    const { colorScheme } = useTheme();
    const t = swayTokens[colorScheme];
    const [expandedGaps, setExpandedGaps] = useState<Record<string, boolean>>({});
    const chunks = useMemo(() => buildDiffChunks(section.lines), [section.lines]);
    const statusLabel = showAdminStatuses ? statusLabelFor(section.status) : null;
    const statusNote = statusNoteFor(section.status);
    const showArticle = section.article.length > 0 && section.article !== section.title;

    return (
        <View
            testID={`mobile-diff-section-${section.key}`}
            className="overflow-hidden rounded-md border"
            style={{ borderColor: t.border, backgroundColor: t.card }}
        >
            <RNPressable
                accessibilityRole="button"
                accessibilityState={{ expanded }}
                onPress={onToggle}
                className="flex-row items-center justify-between gap-2 px-3 py-2.5"
                style={{ backgroundColor: t.surface2, minHeight: MIN_TOUCH_HEIGHT }}
            >
                <View className="flex-1 flex-row items-center gap-2">
                    {expanded ? (
                        <ChevronDown size={16} color={t.mutedForeground} />
                    ) : (
                        <ChevronRight size={16} color={t.mutedForeground} />
                    )}
                    <Text className="flex-1 text-sm font-open-sans-semibold" style={{ color: t.foreground }}>
                        {showArticle ? (
                            <Text className="font-open-sans" style={{ color: t.mutedForeground }}>
                                {`${section.article} / `}
                            </Text>
                        ) : null}
                        {section.title}
                    </Text>
                </View>

                <View className="flex-row items-center gap-1.5">
                    {section.status === "modified" ? (
                        <>
                            {section.additions > 0 ? (
                                <Text className="font-mono text-xs font-semibold" style={{ color: t.success }}>
                                    {`+${section.additions}`}
                                </Text>
                            ) : null}
                            {section.deletions > 0 ? (
                                <Text className="font-mono text-xs font-semibold" style={{ color: t.destructive }}>
                                    {`-${section.deletions}`}
                                </Text>
                            ) : null}
                        </>
                    ) : statusLabel ? (
                        <Text className="text-xs font-open-sans-semibold" style={{ color: t.mutedForeground }}>
                            {statusLabel}
                        </Text>
                    ) : null}
                </View>
            </RNPressable>

            {expanded ? (
                <View style={{ borderTopWidth: 1, borderTopColor: t.border }}>
                    {section.status === "modified" ? (
                        <View testID={`mobile-diff-table-${mode}`}>
                            {chunks.map((chunk, chunkIdx) => {
                                if (chunk.type === "collapsed" && !expandedGaps[chunk.id]) {
                                    return (
                                        <RNPressable
                                            key={chunk.id}
                                            testID={`mobile-diff-expand-gap-${chunk.id}`}
                                            accessibilityRole="button"
                                            onPress={() => setExpandedGaps((prev) => ({ ...prev, [chunk.id]: true }))}
                                            className="flex-row items-center gap-2 px-3 py-2"
                                            style={{
                                                backgroundColor: t.surface1,
                                                borderTopWidth: 1,
                                                borderBottomWidth: 1,
                                                borderColor: t.borderSoft,
                                                minHeight: MIN_TOUCH_HEIGHT,
                                            }}
                                        >
                                            <ChevronsUpDown size={14} color={t.mutedForeground} />
                                            <Text
                                                className="text-xs font-open-sans"
                                                style={{ color: t.mutedForeground }}
                                            >
                                                {PARITY_COPY.bill.legislationDiff.showUnchangedLines(
                                                    chunk.lines.length,
                                                )}
                                            </Text>
                                        </RNPressable>
                                    );
                                }
                                return <DiffChunkBody key={`chunk-${chunkIdx}`} lines={chunk.lines} mode={mode} />;
                            })}
                        </View>
                    ) : (
                        <View className="gap-2 p-3">
                            {statusNote ? (
                                <Text className="text-xs font-open-sans" style={{ color: t.mutedForeground }}>
                                    {statusNote}
                                </Text>
                            ) : null}
                            {section.body ? (
                                <Text
                                    selectable
                                    className="rounded p-2 font-mono text-xs"
                                    style={{ backgroundColor: t.surface1, color: t.foreground }}
                                >
                                    {section.body}
                                </Text>
                            ) : null}
                        </View>
                    )}
                </View>
            ) : null}
        </View>
    );
};

export const LegislationDiffViewer: React.FC<LegislationDiffViewerProps> = ({
    diff,
    swayLocaleName,
    showAdminStatuses = false,
    defaultMode = "unified",
    hideSummaryCount = false,
}) => {
    const { colorScheme } = useTheme();
    const t = swayTokens[colorScheme];
    const { width } = useWindowDimensions();
    const canSplit = width >= SPLIT_MIN_WIDTH;

    const [preferredMode, setPreferredMode] = useState<DiffMode>(defaultMode);
    const [collapsedOverrides, setCollapsedOverrides] = useState<Record<string, boolean>>({});

    const isCollapsed = (sec: IBillDiffSection): boolean => collapsedOverrides[sec.key] ?? sec.status !== "modified";
    const activeMode: DiffMode = canSplit ? preferredMode : "unified";
    const hasModified = diff.sections.some((sec) => sec.status === "modified");
    const allCollapsed = diff.sections.length > 0 && diff.sections.every((sec) => isCollapsed(sec));

    const toggleSection = (sec: IBillDiffSection) => {
        setCollapsedOverrides((prev) => {
            const current = prev[sec.key] ?? sec.status !== "modified";
            return { ...prev, [sec.key]: !current };
        });
    };

    const toggleAll = () => {
        const nextCollapsed = !allCollapsed;
        const next: Record<string, boolean> = {};
        for (const sec of diff.sections) {
            next[sec.key] = nextCollapsed;
        }
        setCollapsedOverrides(next);
    };

    const showHeaderControls = !hideSummaryCount || diff.sections.length > 1 || (canSplit && hasModified);

    return (
        <View testID="mobile-legislation-diff-viewer" className="gap-3">
            {showHeaderControls ? (
                <View className="flex-row flex-wrap items-center justify-between gap-2">
                    {hideSummaryCount ? (
                        <View />
                    ) : (
                        <View className="flex-row flex-wrap items-center gap-2">
                            <Text className="text-xs font-open-sans" style={{ color: t.mutedForeground }}>
                                {`${PARITY_COPY.bill.legislationDiff.sectionsAmended(diff.sections_modified)} against ${formatLawTarget(diff.target, swayLocaleName)}`}
                            </Text>
                            {diff.total_additions > 0 || diff.total_deletions > 0 ? (
                                <View className="flex-row items-center gap-1.5">
                                    <Text className="font-mono text-xs font-semibold" style={{ color: t.success }}>
                                        {`+${diff.total_additions}`}
                                    </Text>
                                    <Text className="font-mono text-xs font-semibold" style={{ color: t.destructive }}>
                                        {`-${diff.total_deletions}`}
                                    </Text>
                                </View>
                            ) : null}
                        </View>
                    )}

                    <View className="flex-row items-center gap-2">
                        {diff.sections.length > 1 ? (
                            <RNPressable
                                testID="mobile-diff-toggle-all"
                                accessibilityRole="button"
                                onPress={toggleAll}
                                style={{ minHeight: MIN_TOUCH_HEIGHT, justifyContent: "center" }}
                            >
                                <Text
                                    className="text-xs font-open-sans-semibold underline"
                                    style={{ color: t.mutedForeground }}
                                >
                                    {allCollapsed
                                        ? PARITY_COPY.bill.legislationDiff.expandAll
                                        : PARITY_COPY.bill.legislationDiff.collapseAll}
                                </Text>
                            </RNPressable>
                        ) : null}

                        {canSplit && hasModified ? (
                            <View
                                className="flex-row overflow-hidden rounded-md border"
                                style={{ borderColor: t.border, backgroundColor: t.surface1 }}
                            >
                                <RNPressable
                                    testID="mobile-diff-mode-unified"
                                    accessibilityRole="button"
                                    accessibilityState={{ selected: activeMode === "unified" }}
                                    onPress={() => setPreferredMode("unified")}
                                    className="px-2.5 py-1.5"
                                    style={{
                                        minHeight: MIN_TOUCH_HEIGHT,
                                        justifyContent: "center",
                                        backgroundColor: activeMode === "unified" ? t.card : "transparent",
                                    }}
                                >
                                    <Text
                                        className="text-xs font-open-sans-semibold"
                                        style={{
                                            color: activeMode === "unified" ? t.foreground : t.mutedForeground,
                                        }}
                                    >
                                        {PARITY_COPY.bill.legislationDiff.unified}
                                    </Text>
                                </RNPressable>
                                <RNPressable
                                    testID="mobile-diff-mode-split"
                                    accessibilityRole="button"
                                    accessibilityState={{ selected: activeMode === "split" }}
                                    onPress={() => setPreferredMode("split")}
                                    className="px-2.5 py-1.5"
                                    style={{
                                        minHeight: MIN_TOUCH_HEIGHT,
                                        justifyContent: "center",
                                        borderLeftWidth: 1,
                                        borderLeftColor: t.border,
                                        backgroundColor: activeMode === "split" ? t.card : "transparent",
                                    }}
                                >
                                    <Text
                                        className="text-xs font-open-sans-semibold"
                                        style={{
                                            color: activeMode === "split" ? t.foreground : t.mutedForeground,
                                        }}
                                    >
                                        {PARITY_COPY.bill.legislationDiff.split}
                                    </Text>
                                </RNPressable>
                            </View>
                        ) : null}
                    </View>
                </View>
            ) : null}

            <View className="gap-3">
                {diff.sections.map((section) => (
                    <SectionBlock
                        key={section.key}
                        section={section}
                        mode={activeMode}
                        expanded={!isCollapsed(section)}
                        onToggle={() => toggleSection(section)}
                        showAdminStatuses={showAdminStatuses}
                    />
                ))}
            </View>
        </View>
    );
};

export default LegislationDiffViewer;
