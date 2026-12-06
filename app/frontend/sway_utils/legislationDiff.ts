export type TBillDiffLineKind = "context" | "add" | "del";

export type TBillDiffSectionStatus = "modified" | "referenced_only" | "section_not_found" | "operation_failed";

export interface IBillDiffLine {
    kind: TBillDiffLineKind;
    old_line: number | null;
    new_line: number | null;
    text: string;
}

export interface IBillDiffSection {
    key: string;
    article: string;
    title: string;
    status: TBillDiffSectionStatus;
    additions: number;
    deletions: number;
    lines: IBillDiffLine[];
    body: string | null;
}

export interface IBillDiffSummary {
    target: string | null;
    generated_at: string | null;
    sections_modified: number;
    sections_referenced: number;
    sections_not_found: number;
    sections_failed: number;
    total_additions: number;
    total_deletions: number;
}

export interface IBillDiff extends IBillDiffSummary {
    sections: IBillDiffSection[];
}

export interface IInlineSpan {
    text: string;
    changed: boolean;
}

export type TDiffChunk =
    | { type: "lines"; lines: IBillDiffLine[] }
    | { type: "collapsed"; id: string; lines: IBillDiffLine[] };

export interface IUnifiedDiffRow {
    key: string;
    line: IBillDiffLine;
    spans?: IInlineSpan[];
}

export interface ISplitDiffRow {
    key: string;
    left: IBillDiffLine | null;
    right: IBillDiffLine | null;
    leftSpans?: IInlineSpan[];
    rightSpans?: IInlineSpan[];
}

const MAX_LCS_CELLS = 250_000;
const MIN_COLLAPSE_RUN = 4;

export const isBillDiffFresh = (
    diff: IBillDiff | null | undefined,
    summary: IBillDiffSummary | null | undefined,
): boolean => {
    if (!diff || !summary) return false;
    return (
        diff.target === summary.target &&
        diff.generated_at === summary.generated_at &&
        diff.sections_modified === summary.sections_modified &&
        diff.sections_referenced === summary.sections_referenced &&
        diff.sections_not_found === summary.sections_not_found &&
        diff.sections_failed === summary.sections_failed &&
        diff.total_additions === summary.total_additions &&
        diff.total_deletions === summary.total_deletions
    );
};

export interface ILocaleNameRef {
    id?: number | null;
    name?: string | null;
}

export const resolveBillLocaleName = (
    billLocaleId: number | null | undefined,
    swayLocales: ReadonlyArray<ILocaleNameRef> | null | undefined,
    fallbackLocale?: ILocaleNameRef | null,
): string | null => {
    if (billLocaleId !== null && billLocaleId !== undefined) {
        const matched = swayLocales?.find((locale) => locale.id === billLocaleId);
        if (matched?.name) return matched.name;
        if (fallbackLocale && fallbackLocale.id === billLocaleId && fallbackLocale.name) {
            return fallbackLocale.name;
        }
        return null;
    }
    return fallbackLocale?.name ?? null;
};

export const formatLawTarget = (target: string | null | undefined, swayLocaleName?: string | null): string => {
    const locale = (swayLocaleName ?? "").trim().toLowerCase();
    if (target === "charter") {
        return locale.startsWith("baltimore") ? "the City Charter" : "the Charter";
    }
    if (target === "code") {
        if (locale.startsWith("congress")) return "the U.S. Code";
        if (locale.startsWith("maryland")) return "the Maryland Code";
        if (locale.startsWith("baltimore")) return "the City Code";
        return "existing law";
    }
    if (target && target.trim().length > 0) return target.trim();
    return "existing law";
};

const tokenize = (text: string): string[] => text.match(/\s+|[^\s\w]+|\w+/g) ?? [];

const mergeSpans = (spans: IInlineSpan[]): IInlineSpan[] => {
    const merged: IInlineSpan[] = [];
    for (const span of spans) {
        if (span.text.length === 0) continue;
        const prev = merged[merged.length - 1];
        if (prev && prev.changed === span.changed) {
            prev.text += span.text;
        } else {
            merged.push({ ...span });
        }
    }
    return merged;
};

export const computeWordHighlights = (
    oldText: string,
    newText: string,
): { oldSpans: IInlineSpan[]; newSpans: IInlineSpan[] } => {
    if (oldText === newText) {
        return {
            oldSpans: oldText ? [{ text: oldText, changed: false }] : [],
            newSpans: newText ? [{ text: newText, changed: false }] : [],
        };
    }

    const oldTokens = tokenize(oldText);
    const newTokens = tokenize(newText);

    if (oldTokens.length === 0 || newTokens.length === 0 || oldTokens.length * newTokens.length > MAX_LCS_CELLS) {
        return {
            oldSpans: oldText ? [{ text: oldText, changed: true }] : [],
            newSpans: newText ? [{ text: newText, changed: true }] : [],
        };
    }

    const m = oldTokens.length;
    const n = newTokens.length;
    const cols = n + 1;
    const dp = new Uint32Array((m + 1) * cols);

    for (let row = m - 1; row >= 0; row--) {
        const rowOffset = row * cols;
        const nextRowOffset = (row + 1) * cols;
        for (let col = n - 1; col >= 0; col--) {
            if (oldTokens[row] === newTokens[col]) {
                dp[rowOffset + col] = dp[nextRowOffset + col + 1] + 1;
            } else {
                const down = dp[nextRowOffset + col];
                const right = dp[rowOffset + col + 1];
                dp[rowOffset + col] = down >= right ? down : right;
            }
        }
    }

    const oldRaw: IInlineSpan[] = [];
    const newRaw: IInlineSpan[] = [];
    let i = 0;
    let j = 0;

    while (i < m && j < n) {
        if (oldTokens[i] === newTokens[j]) {
            oldRaw.push({ text: oldTokens[i], changed: false });
            newRaw.push({ text: newTokens[j], changed: false });
            i++;
            j++;
        } else if (dp[(i + 1) * cols + j] >= dp[i * cols + j + 1]) {
            oldRaw.push({ text: oldTokens[i], changed: true });
            i++;
        } else {
            newRaw.push({ text: newTokens[j], changed: true });
            j++;
        }
    }
    while (i < m) {
        oldRaw.push({ text: oldTokens[i], changed: true });
        i++;
    }
    while (j < n) {
        newRaw.push({ text: newTokens[j], changed: true });
        j++;
    }

    return {
        oldSpans: mergeSpans(oldRaw),
        newSpans: mergeSpans(newRaw),
    };
};

export const buildDiffChunks = (lines: IBillDiffLine[], contextLines = 3): TDiffChunk[] => {
    if (lines.length === 0) return [];

    const visible = new Array<boolean>(lines.length).fill(false);
    let anyChange = false;

    for (let idx = 0; idx < lines.length; idx++) {
        if (lines[idx].kind !== "context") {
            anyChange = true;
            const start = Math.max(0, idx - contextLines);
            const end = Math.min(lines.length - 1, idx + contextLines);
            for (let k = start; k <= end; k++) {
                visible[k] = true;
            }
        }
    }

    if (!anyChange) {
        return [{ type: "lines", lines }];
    }

    const chunks: TDiffChunk[] = [];
    let i = 0;
    let gapIndex = 0;

    while (i < lines.length) {
        if (visible[i]) {
            const group: IBillDiffLine[] = [];
            while (i < lines.length && visible[i]) {
                group.push(lines[i]);
                i++;
            }
            const prev = chunks[chunks.length - 1];
            if (prev && prev.type === "lines") {
                prev.lines.push(...group);
            } else {
                chunks.push({ type: "lines", lines: group });
            }
        } else {
            const hidden: IBillDiffLine[] = [];
            while (i < lines.length && !visible[i]) {
                hidden.push(lines[i]);
                i++;
            }
            if (hidden.length < MIN_COLLAPSE_RUN) {
                const prev = chunks[chunks.length - 1];
                if (prev && prev.type === "lines") {
                    prev.lines.push(...hidden);
                } else {
                    chunks.push({ type: "lines", lines: hidden });
                }
            } else {
                chunks.push({ type: "collapsed", id: `gap-${gapIndex++}`, lines: hidden });
            }
        }
    }

    return chunks;
};

export const buildUnifiedRows = (lines: IBillDiffLine[]): IUnifiedDiffRow[] => {
    const rows: IUnifiedDiffRow[] = [];
    let i = 0;

    while (i < lines.length) {
        if (lines[i].kind === "context") {
            rows.push({
                key: `u-${i}-${lines[i].old_line ?? ""}-${lines[i].new_line ?? ""}`,
                line: lines[i],
            });
            i++;
            continue;
        }

        const dels: Array<{ index: number; line: IBillDiffLine }> = [];
        while (i < lines.length && lines[i].kind === "del") {
            dels.push({ index: i, line: lines[i] });
            i++;
        }

        const adds: Array<{ index: number; line: IBillDiffLine }> = [];
        while (i < lines.length && lines[i].kind === "add") {
            adds.push({ index: i, line: lines[i] });
            i++;
        }

        const pairCount = Math.min(dels.length, adds.length);
        const pairedHighlights = new Array<{ oldSpans: IInlineSpan[]; newSpans: IInlineSpan[] }>(pairCount);
        for (let p = 0; p < pairCount; p++) {
            pairedHighlights[p] = computeWordHighlights(dels[p].line.text, adds[p].line.text);
        }

        for (let p = 0; p < dels.length; p++) {
            rows.push({
                key: `u-del-${dels[p].index}-${dels[p].line.old_line ?? ""}`,
                line: dels[p].line,
                spans: p < pairCount ? pairedHighlights[p].oldSpans : undefined,
            });
        }

        for (let p = 0; p < adds.length; p++) {
            rows.push({
                key: `u-add-${adds[p].index}-${adds[p].line.new_line ?? ""}`,
                line: adds[p].line,
                spans: p < pairCount ? pairedHighlights[p].newSpans : undefined,
            });
        }
    }

    return rows;
};

export const buildSplitRows = (lines: IBillDiffLine[]): ISplitDiffRow[] => {
    const rows: ISplitDiffRow[] = [];
    let i = 0;

    while (i < lines.length) {
        if (lines[i].kind === "context") {
            rows.push({
                key: `s-${i}-${lines[i].old_line ?? ""}-${lines[i].new_line ?? ""}`,
                left: lines[i],
                right: lines[i],
            });
            i++;
            continue;
        }

        const dels: IBillDiffLine[] = [];
        while (i < lines.length && lines[i].kind === "del") {
            dels.push(lines[i]);
            i++;
        }

        const adds: IBillDiffLine[] = [];
        while (i < lines.length && lines[i].kind === "add") {
            adds.push(lines[i]);
            i++;
        }

        const count = Math.max(dels.length, adds.length);
        for (let p = 0; p < count; p++) {
            const left = dels[p] ?? null;
            const right = adds[p] ?? null;
            const highlights = left && right ? computeWordHighlights(left.text, right.text) : undefined;
            rows.push({
                key: `s-chg-${i}-${p}-${left?.old_line ?? ""}-${right?.new_line ?? ""}`,
                left,
                right,
                leftSpans: highlights?.oldSpans,
                rightSpans: highlights?.newSpans,
            });
        }
    }

    return rows;
};

const HUNK_HEADER_RE = /^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@/;
const TARGET_HEADER_RE = /^-\s+\*\*Target:\*\*\s*(.+?)\s*$/;
const GENERATED_HEADER_RE = /^-\s+\*\*Generated:\*\*\s*(.+?)\s*$/;
const BOUNDARY_OPEN_RE = /^<(?:untrusted_[a-z0-9_]+|BILL-CONTENT-BOUNDARY-[0-9a-f]+)>$/i;
const BOUNDARY_CLOSE_RE = /^<\/(?:untrusted_[a-z0-9_]+|BILL-CONTENT-BOUNDARY-[0-9a-f]+)>$/i;
const TRUNCATION_NOTICE_RE = /^\[\.\.\.\s*source text truncated\b[^\]]*\]$/i;

type TFenceDelimiter = "```" | "'''";

const fencePrefix = (trimmed: string): TFenceDelimiter | null => {
    if (trimmed.startsWith("```")) return "```";
    if (trimmed.startsWith("'''")) return "'''";
    return null;
};

const slugify = (value: string): string =>
    value
        .toLowerCase()
        .replace(/[^a-z0-9]+/g, "-")
        .replace(/^-+|-+$/g, "");

const extractFencedBlock = (rawLines: string[], language: string | null): string[] | null => {
    let openFence: TFenceDelimiter | null = null;
    const collected: string[] = [];

    for (const line of rawLines) {
        const trimmed = line.trimEnd();
        if (openFence === null) {
            const prefix = fencePrefix(trimmed);
            if (prefix !== null) {
                if (language !== null) {
                    if (trimmed === `${prefix}${language}`) openFence = prefix;
                } else if (trimmed === prefix) {
                    openFence = prefix;
                }
            }
        } else if (trimmed === openFence) {
            return collected;
        } else {
            collected.push(line);
        }
    }

    if (openFence !== null && language === "diff") {
        while (collected.length > 0) {
            const last = collected[collected.length - 1].trim();
            if (last.length === 0 || TRUNCATION_NOTICE_RE.test(last)) {
                collected.pop();
            } else {
                break;
            }
        }
        return collected.length > 0 ? collected : null;
    }

    return null;
};

const parseDiffLines = (rawDiffLines: string[]): { lines: IBillDiffLine[]; additions: number; deletions: number } => {
    let oldLine = 0;
    let newLine = 0;
    let additions = 0;
    let deletions = 0;
    const parsed: IBillDiffLine[] = [];

    for (const raw of rawDiffLines) {
        const line = raw.replace(/\r$/, "");
        if (line.length === 0) continue;

        const hunk = HUNK_HEADER_RE.exec(line);
        if (hunk) {
            oldLine = Number.parseInt(hunk[1], 10) - 1;
            newLine = Number.parseInt(hunk[2], 10) - 1;
            continue;
        }

        const prefix = line[0];
        const content = line.slice(1);
        if (prefix === "+") {
            newLine++;
            additions++;
            parsed.push({ kind: "add", old_line: null, new_line: newLine, text: content });
        } else if (prefix === "-") {
            oldLine++;
            deletions++;
            parsed.push({ kind: "del", old_line: oldLine, new_line: null, text: content });
        } else if (prefix === " ") {
            oldLine++;
            newLine++;
            parsed.push({ kind: "context", old_line: oldLine, new_line: newLine, text: content });
        } else {
            oldLine++;
            newLine++;
            parsed.push({ kind: "context", old_line: oldLine, new_line: newLine, text: line });
        }
    }

    return { lines: parsed, additions, deletions };
};

const unwrapPromptDiffEnvelope = (markdown: string): string => {
    let text = markdown.replace(/\r\n/g, "\n");
    text = text.replace(/^## Bill diff \(bill vs\. existing law\)\s*\n+/, "");
    // @lat: [[legislation-diff-viewer#Why the prompt modal keeps a raw toggle]]
    const lines = text.split("\n");
    const firstNonEmpty = lines.findIndex((l) => l.trim().length > 0);
    if (firstNonEmpty >= 0 && BOUNDARY_OPEN_RE.test(lines[firstNonEmpty].trim())) {
        lines.splice(firstNonEmpty, 1);
    }
    for (let idx = lines.length - 1; idx >= 0; idx--) {
        if (lines[idx].trim().length === 0) continue;
        if (BOUNDARY_CLOSE_RE.test(lines[idx].trim())) {
            lines.splice(idx, 1);
        }
        break;
    }
    return lines.join("\n");
};

export const parseMarkdownDiffDocument = (markdown: string | null | undefined): IBillDiff | null => {
    if (!markdown || markdown.trim().length === 0) return null;

    const text = unwrapPromptDiffEnvelope(markdown);
    if (!text.includes("```diff") && !text.includes("'''diff")) return null;

    let target: string | null = null;
    let generatedAt: string | null = null;
    let currentArticle = "";
    let openFence: TFenceDelimiter | null = null;

    const rawSections: Array<{ article: string; heading: string; rawLines: string[] }> = [];
    let currentSection: { article: string; heading: string; rawLines: string[] } | null = null;

    for (const line of text.split("\n")) {
        const stripped = line.trimEnd();

        if (!currentSection && openFence === null) {
            const targetMatch = TARGET_HEADER_RE.exec(stripped);
            if (targetMatch) {
                target = targetMatch[1].trim() || null;
                continue;
            }
            const generatedMatch = GENERATED_HEADER_RE.exec(stripped);
            if (generatedMatch) {
                generatedAt = generatedMatch[1].trim() || null;
                continue;
            }
        }

        if (openFence === null) {
            const prefix = fencePrefix(stripped);
            if (prefix !== null) {
                openFence = prefix;
                if (currentSection) currentSection.rawLines.push(line);
                continue;
            }
        } else if (stripped === openFence) {
            openFence = null;
            if (currentSection) currentSection.rawLines.push(line);
            continue;
        }

        if (openFence === null && stripped.startsWith("## ") && !stripped.startsWith("### ")) {
            currentArticle = stripped.slice(3).trim();
            currentSection = null;
            continue;
        }

        if (openFence === null && stripped.startsWith("### ")) {
            currentSection = {
                article: currentArticle,
                heading: stripped.slice(4).trim(),
                rawLines: [],
            };
            rawSections.push(currentSection);
            continue;
        }

        if (currentSection) {
            currentSection.rawLines.push(line);
        }
    }

    const sections: IBillDiffSection[] = rawSections.map((entry, idx) => {
        const title = entry.heading.replace(/^Section\s+/, "").trim() || entry.heading;
        const key = slugify(`${idx}-${entry.article}-${title}`) || `section-${idx}`;
        const diffBlock = extractFencedBlock(entry.rawLines, "diff");

        if (diffBlock) {
            const { lines, additions, deletions } = parseDiffLines(diffBlock);
            return {
                key,
                article: entry.article,
                title,
                status: "modified",
                additions,
                deletions,
                lines,
                body: null,
            };
        }

        const joined = entry.rawLines.join("\n");
        const plainBlock = extractFencedBlock(entry.rawLines, null);
        const body = plainBlock ? plainBlock.join("\n").trim() || null : null;

        let status: TBillDiffSectionStatus = "referenced_only";
        if (joined.includes("Section not found:") || entry.article === "Unresolved References") {
            status = "section_not_found";
        } else if (joined.includes("**Warning:**")) {
            status = "operation_failed";
        }

        return {
            key,
            article: entry.article,
            title,
            status,
            additions: 0,
            deletions: 0,
            lines: [],
            body,
        };
    });

    const sectionsModified = sections.filter((s) => s.status === "modified").length;
    if (sectionsModified === 0) return null;

    return {
        target,
        generated_at: generatedAt,
        sections_modified: sectionsModified,
        sections_referenced: sections.filter((s) => s.status === "referenced_only").length,
        sections_not_found: sections.filter((s) => s.status === "section_not_found").length,
        sections_failed: sections.filter((s) => s.status === "operation_failed").length,
        total_additions: sections.reduce((sum, s) => sum + s.additions, 0),
        total_deletions: sections.reduce((sum, s) => sum + s.deletions, 0),
        sections,
    };
};
