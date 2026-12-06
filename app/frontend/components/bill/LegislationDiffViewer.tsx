import { ChevronDown, ChevronRight, UnfoldVertical } from "lucide-react";
import React, { useMemo, useState } from "react";

import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";
import {
    buildDiffChunks,
    buildSplitRows,
    buildUnifiedRows,
    formatLawTarget,
    type IBillDiff,
    type IBillDiffLine,
    type IBillDiffSection,
    type IInlineSpan,
} from "app/frontend/sway_utils/legislationDiff";

type TDiffMode = "unified" | "split";

interface IProps {
    diff: IBillDiff;
    swayLocaleName?: string | null;
    showAdminStatuses?: boolean;
    defaultMode?: TDiffMode;
    hideSummaryCount?: boolean;
}

const renderSpans = (text: string, spans: IInlineSpan[] | undefined, highlightClass: string): React.ReactNode => {
    if (!spans || spans.length === 0) {
        return text.length > 0 ? text : "\u00a0";
    }
    return spans.map((span, idx) =>
        span.changed ? (
            <mark key={idx} className={`rounded-[2px] text-inherit ${highlightClass}`}>
                {span.text}
            </mark>
        ) : (
            <React.Fragment key={idx}>{span.text}</React.Fragment>
        ),
    );
};

interface IUnifiedChunkProps {
    lines: IBillDiffLine[];
}

const UnifiedChunkRows: React.FC<IUnifiedChunkProps> = ({ lines }) => {
    const rows = useMemo(() => buildUnifiedRows(lines), [lines]);

    return (
        <>
            {rows.map(({ key, line, spans }) => {
                const isAdd = line.kind === "add";
                const isDel = line.kind === "del";
                const rowBg = isAdd ? "bg-success/12" : isDel ? "bg-destructive/12" : "";
                const gutterBg = isAdd
                    ? "bg-success/18 text-success"
                    : isDel
                      ? "bg-destructive/18 text-destructive"
                      : "text-muted-foreground";
                const sign = isAdd ? "+" : isDel ? "-" : " ";
                const highlight = isAdd ? "bg-success/28" : isDel ? "bg-destructive/28" : "";

                return (
                    <tr key={key} className={`align-top ${rowBg}`}>
                        <td
                            className={`w-10 select-none border-r border-border/50 px-2 py-0.5 text-right font-mono text-[11px] leading-5 tabular-nums ${gutterBg}`}
                        >
                            {line.old_line ?? ""}
                        </td>
                        <td
                            className={`w-10 select-none border-r border-border/50 px-2 py-0.5 text-right font-mono text-[11px] leading-5 tabular-nums ${gutterBg}`}
                        >
                            {line.new_line ?? ""}
                        </td>
                        <td className="px-2.5 py-0.5 font-mono text-xs leading-5 text-foreground whitespace-pre-wrap break-words">
                            <span
                                aria-hidden="true"
                                className={`mr-2 inline-block w-2.5 select-none font-semibold ${isAdd ? "text-success" : isDel ? "text-destructive" : "text-muted-foreground"}`}
                            >
                                {sign}
                            </span>
                            {isAdd && <span className="sr-only">Added: </span>}
                            {isDel && <span className="sr-only">Removed: </span>}
                            {renderSpans(line.text, spans, highlight)}
                        </td>
                    </tr>
                );
            })}
        </>
    );
};

interface ISplitChunkProps {
    lines: IBillDiffLine[];
}

const SplitChunkRows: React.FC<ISplitChunkProps> = ({ lines }) => {
    const rows = useMemo(() => buildSplitRows(lines), [lines]);

    return (
        <>
            {rows.map(({ key, left, right, leftSpans, rightSpans }) => {
                const leftDel = left?.kind === "del";
                const rightAdd = right?.kind === "add";
                const leftBg = left === null ? "bg-surface-1/60" : leftDel ? "bg-destructive/12" : "";
                const rightBg = right === null ? "bg-surface-1/60" : rightAdd ? "bg-success/12" : "";
                const leftGutter =
                    left === null
                        ? "bg-surface-1/60 text-muted-foreground"
                        : leftDel
                          ? "bg-destructive/18 text-destructive"
                          : "text-muted-foreground";
                const rightGutter =
                    right === null
                        ? "bg-surface-1/60 text-muted-foreground"
                        : rightAdd
                          ? "bg-success/18 text-success"
                          : "text-muted-foreground";

                return (
                    <tr key={key} className="align-top">
                        <td
                            className={`w-10 select-none border-r border-border/50 px-2 py-0.5 text-right font-mono text-[11px] leading-5 tabular-nums ${leftGutter}`}
                        >
                            {left?.old_line ?? ""}
                        </td>
                        <td
                            className={`w-[calc(50%-2.5rem)] border-r border-border px-2.5 py-0.5 font-mono text-xs leading-5 text-foreground whitespace-pre-wrap break-words ${leftBg}`}
                        >
                            {left ? (
                                <>
                                    <span
                                        aria-hidden="true"
                                        className={`mr-1.5 inline-block w-2.5 select-none font-semibold ${leftDel ? "text-destructive" : "text-muted-foreground"}`}
                                    >
                                        {leftDel ? "-" : " "}
                                    </span>
                                    {leftDel && <span className="sr-only">Removed: </span>}
                                    {renderSpans(left.text, leftSpans, "bg-destructive/28")}
                                </>
                            ) : (
                                "\u00a0"
                            )}
                        </td>
                        <td
                            className={`w-10 select-none border-r border-border/50 px-2 py-0.5 text-right font-mono text-[11px] leading-5 tabular-nums ${rightGutter}`}
                        >
                            {right?.new_line ?? ""}
                        </td>
                        <td
                            className={`w-[calc(50%-2.5rem)] px-2.5 py-0.5 font-mono text-xs leading-5 text-foreground whitespace-pre-wrap break-words ${rightBg}`}
                        >
                            {right ? (
                                <>
                                    <span
                                        aria-hidden="true"
                                        className={`mr-1.5 inline-block w-2.5 select-none font-semibold ${rightAdd ? "text-success" : "text-muted-foreground"}`}
                                    >
                                        {rightAdd ? "+" : " "}
                                    </span>
                                    {rightAdd && <span className="sr-only">Added: </span>}
                                    {renderSpans(right.text, rightSpans, "bg-success/28")}
                                </>
                            ) : (
                                "\u00a0"
                            )}
                        </td>
                    </tr>
                );
            })}
        </>
    );
};

interface ISectionBlockProps {
    section: IBillDiffSection;
    mode: TDiffMode;
    expanded: boolean;
    onToggle: () => void;
    showAdminStatuses: boolean;
}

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

const DiffSectionBlock: React.FC<ISectionBlockProps> = ({ section, mode, expanded, onToggle, showAdminStatuses }) => {
    const [expandedGaps, setExpandedGaps] = useState<Record<string, boolean>>({});
    const chunks = useMemo(() => buildDiffChunks(section.lines), [section.lines]);
    const statusLabel = showAdminStatuses ? statusLabelFor(section.status) : null;
    const statusNote = statusNoteFor(section.status);
    const showArticle = section.article.length > 0 && section.article !== section.title;
    const colSpan = mode === "split" ? 4 : 3;

    const expandGap = (gapId: string) => {
        setExpandedGaps((prev) => ({ ...prev, [gapId]: true }));
    };

    return (
        <div
            className="overflow-hidden rounded-md border border-border bg-card"
            data-testid={`diff-section-${section.key}`}
        >
            <button
                type="button"
                onClick={onToggle}
                aria-expanded={expanded}
                className="flex w-full cursor-pointer items-center justify-between gap-3 bg-surface-2 px-3 py-2 text-left transition-colors hover:bg-surface-3/60 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
            >
                <span className="flex min-w-0 items-center gap-2">
                    {expanded ? (
                        <ChevronDown className="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
                    ) : (
                        <ChevronRight className="size-4 shrink-0 text-muted-foreground" aria-hidden="true" />
                    )}
                    <span className="min-w-0 text-sm font-semibold text-foreground break-words">
                        {showArticle && <span className="font-normal text-muted-foreground">{section.article} / </span>}
                        {section.title}
                    </span>
                </span>
                <span className="flex shrink-0 items-center gap-2 font-mono text-xs tabular-nums">
                    {section.status === "modified" ? (
                        <>
                            {section.additions > 0 && (
                                <span className="font-semibold text-success">+{section.additions}</span>
                            )}
                            {section.deletions > 0 && (
                                <span className="font-semibold text-destructive">-{section.deletions}</span>
                            )}
                        </>
                    ) : (
                        statusLabel && (
                            <span className="font-sans text-xs font-medium text-muted-foreground">{statusLabel}</span>
                        )
                    )}
                </span>
            </button>

            {expanded && (
                <div className="border-t border-border">
                    {section.status === "modified" ? (
                        <div className="overflow-x-auto">
                            <table
                                className={`w-full border-collapse ${mode === "split" ? "hidden md:table md:table-fixed" : "table"}`}
                                data-testid={`diff-table-${mode}`}
                            >
                                {mode === "split" && (
                                    <colgroup>
                                        <col className="w-10" />
                                        <col />
                                        <col className="w-10" />
                                        <col />
                                    </colgroup>
                                )}
                                <tbody>
                                    {chunks.map((chunk, chunkIdx) => {
                                        if (chunk.type === "collapsed" && !expandedGaps[chunk.id]) {
                                            return (
                                                <tr key={chunk.id} className="border-y border-border/60 bg-surface-1">
                                                    <td colSpan={colSpan} className="p-0">
                                                        <button
                                                            type="button"
                                                            onClick={() => expandGap(chunk.id)}
                                                            className="flex w-full cursor-pointer items-center gap-2 px-3 py-1.5 text-left font-sans text-xs text-muted-foreground hover:bg-surface-2 hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
                                                            data-testid={`diff-expand-gap-${chunk.id}`}
                                                        >
                                                            <UnfoldVertical
                                                                className="size-3.5 shrink-0"
                                                                aria-hidden="true"
                                                            />
                                                            <span>
                                                                {PARITY_COPY.bill.legislationDiff.showUnchangedLines(
                                                                    chunk.lines.length,
                                                                )}
                                                            </span>
                                                        </button>
                                                    </td>
                                                </tr>
                                            );
                                        }
                                        return mode === "split" ? (
                                            <SplitChunkRows key={`chunk-${chunkIdx}`} lines={chunk.lines} />
                                        ) : (
                                            <UnifiedChunkRows key={`chunk-${chunkIdx}`} lines={chunk.lines} />
                                        );
                                    })}
                                </tbody>
                            </table>

                            {mode === "split" && (
                                <table
                                    className="w-full border-collapse md:hidden"
                                    data-testid="diff-table-unified-narrow"
                                >
                                    <tbody>
                                        {chunks.map((chunk, chunkIdx) => {
                                            if (chunk.type === "collapsed" && !expandedGaps[chunk.id]) {
                                                return (
                                                    <tr
                                                        key={chunk.id}
                                                        className="border-y border-border/60 bg-surface-1"
                                                    >
                                                        <td colSpan={3} className="p-0">
                                                            <button
                                                                type="button"
                                                                onClick={() => expandGap(chunk.id)}
                                                                className="flex w-full cursor-pointer items-center gap-2 px-3 py-1.5 text-left font-sans text-xs text-muted-foreground hover:bg-surface-2 hover:text-foreground focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
                                                            >
                                                                <UnfoldVertical
                                                                    className="size-3.5 shrink-0"
                                                                    aria-hidden="true"
                                                                />
                                                                <span>
                                                                    {PARITY_COPY.bill.legislationDiff.showUnchangedLines(
                                                                        chunk.lines.length,
                                                                    )}
                                                                </span>
                                                            </button>
                                                        </td>
                                                    </tr>
                                                );
                                            }
                                            return <UnifiedChunkRows key={`narrow-${chunkIdx}`} lines={chunk.lines} />;
                                        })}
                                    </tbody>
                                </table>
                            )}
                        </div>
                    ) : (
                        <div className="space-y-2 p-3">
                            {statusNote && <p className="text-xs text-muted-foreground">{statusNote}</p>}
                            {section.body && (
                                <pre className="max-h-72 overflow-auto rounded bg-surface-1 p-2.5 font-mono text-xs leading-5 text-foreground whitespace-pre-wrap break-words">
                                    {section.body}
                                </pre>
                            )}
                        </div>
                    )}
                </div>
            )}
        </div>
    );
};

const LegislationDiffViewer: React.FC<IProps> = ({
    diff,
    swayLocaleName,
    showAdminStatuses = false,
    defaultMode = "unified",
    hideSummaryCount = false,
}) => {
    const [mode, setMode] = useState<TDiffMode>(defaultMode);
    const [collapsedOverrides, setCollapsedOverrides] = useState<Record<string, boolean>>({});

    // @lat: [[legislation-diff-viewer#Why readers and admins see different section subsets]]
    const isCollapsed = (sec: IBillDiffSection): boolean => collapsedOverrides[sec.key] ?? sec.status !== "modified";

    const hasModified = diff.sections.some((sec) => sec.status === "modified");
    const allCollapsed = diff.sections.length > 0 && diff.sections.every((sec) => isCollapsed(sec));
    const targetName = formatLawTarget(diff.target, swayLocaleName);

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

    return (
        <div className="space-y-3" data-testid="legislation-diff-viewer">
            {(!hideSummaryCount || diff.sections.length > 1 || hasModified) && (
                <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-muted-foreground">
                    {hideSummaryCount ? (
                        <div />
                    ) : (
                        <div className="flex flex-wrap items-center gap-x-2.5 gap-y-1">
                            <span>
                                {PARITY_COPY.bill.legislationDiff.sectionsAmended(diff.sections_modified)} against{" "}
                                {targetName}
                            </span>
                            {(diff.total_additions > 0 || diff.total_deletions > 0) && (
                                <span className="inline-flex items-center gap-1.5 font-mono font-semibold tabular-nums">
                                    <span className="text-success">+{diff.total_additions}</span>
                                    <span className="text-destructive">-{diff.total_deletions}</span>
                                </span>
                            )}
                        </div>
                    )}

                    <div className="flex items-center gap-2">
                        {diff.sections.length > 1 && (
                            <button
                                type="button"
                                onClick={toggleAll}
                                className="cursor-pointer text-xs font-medium text-muted-foreground underline-offset-2 hover:text-foreground hover:underline focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring"
                                data-testid="diff-toggle-all"
                            >
                                {allCollapsed
                                    ? PARITY_COPY.bill.legislationDiff.expandAll
                                    : PARITY_COPY.bill.legislationDiff.collapseAll}
                            </button>
                        )}

                        {hasModified && (
                            <fieldset
                                aria-label="Diff view mode"
                                className="m-0 hidden items-center overflow-hidden rounded-md border border-border bg-surface-1 p-0 md:inline-flex"
                            >
                                <button
                                    type="button"
                                    onClick={() => setMode("unified")}
                                    aria-pressed={mode === "unified"}
                                    data-testid="diff-mode-unified"
                                    className={`cursor-pointer px-2.5 py-1 text-xs font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring ${
                                        mode === "unified"
                                            ? "bg-card text-foreground"
                                            : "text-muted-foreground hover:text-foreground"
                                    }`}
                                >
                                    {PARITY_COPY.bill.legislationDiff.unified}
                                </button>
                                <button
                                    type="button"
                                    onClick={() => setMode("split")}
                                    aria-pressed={mode === "split"}
                                    data-testid="diff-mode-split"
                                    className={`cursor-pointer border-l border-border px-2.5 py-1 text-xs font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring ${
                                        mode === "split"
                                            ? "bg-card text-foreground"
                                            : "text-muted-foreground hover:text-foreground"
                                    }`}
                                >
                                    {PARITY_COPY.bill.legislationDiff.split}
                                </button>
                            </fieldset>
                        )}
                    </div>
                </div>
            )}

            <div className="space-y-3">
                {diff.sections.map((section) => (
                    <DiffSectionBlock
                        key={section.key}
                        section={section}
                        mode={mode}
                        expanded={!isCollapsed(section)}
                        onToggle={() => toggleSection(section)}
                        showAdminStatuses={showAdminStatuses}
                    />
                ))}
            </div>
        </div>
    );
};

export default LegislationDiffViewer;
