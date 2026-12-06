import { describe, expect, it } from "vitest";
import {
    buildDiffChunks,
    buildSplitRows,
    buildUnifiedRows,
    computeWordHighlights,
    formatLawTarget,
    isBillDiffFresh,
    parseMarkdownDiffDocument,
    resolveBillLocaleName,
    type IBillDiff,
    type IBillDiffLine,
    type IBillDiffSummary,
} from "app/frontend/sway_utils/legislationDiff";

describe("legislationDiff", () => {
    describe("formatLawTarget", () => {
        it("maps known targets by locale and falls back to existing law", () => {
            expect(formatLawTarget("charter")).toBe("the Charter");
            expect(formatLawTarget("charter", null)).toBe("the Charter");
            expect(formatLawTarget("charter", "baltimore-maryland-united_states")).toBe("the City Charter");
            expect(formatLawTarget("charter", "maryland-maryland-united_states")).toBe("the Charter");
            expect(formatLawTarget("code", "baltimore-maryland-united_states")).toBe("the City Code");
            expect(formatLawTarget("code", "congress-congress-united_states")).toBe("the U.S. Code");
            expect(formatLawTarget("code", "maryland-maryland-united_states")).toBe("the Maryland Code");
            expect(formatLawTarget("code")).toBe("existing law");
            expect(formatLawTarget("code", "other-locale")).toBe("existing law");
            expect(formatLawTarget("Maryland Code")).toBe("Maryland Code");
            expect(formatLawTarget(null)).toBe("existing law");
        });
    });

    describe("resolveBillLocaleName", () => {
        const baltimore = { id: 1, name: "baltimore-maryland-united_states" };
        const maryland = { id: 2, name: "maryland-maryland-united_states" };
        const congress = { id: 3, name: "congress-congress-united_states" };

        it("prefers the bill's sway_locale_id in sway_locales over the active fallback locale", () => {
            expect(resolveBillLocaleName(2, [baltimore, maryland, congress], baltimore)).toBe(
                "maryland-maryland-united_states",
            );
            expect(resolveBillLocaleName(3, [baltimore, maryland, congress], baltimore)).toBe(
                "congress-congress-united_states",
            );
        });

        it("returns fallbackLocale name when billLocaleId matches fallbackLocale.id or is nullish", () => {
            expect(resolveBillLocaleName(1, [], baltimore)).toBe("baltimore-maryland-united_states");
            expect(resolveBillLocaleName(null, [baltimore, maryland], baltimore)).toBe(
                "baltimore-maryland-united_states",
            );
            expect(resolveBillLocaleName(undefined, [baltimore, maryland], baltimore)).toBe(
                "baltimore-maryland-united_states",
            );
        });

        it("returns null instead of mislabeling when billLocaleId is missing from sway_locales and differs from fallbackLocale", () => {
            expect(resolveBillLocaleName(99, [baltimore, maryland], baltimore)).toBeNull();
            expect(resolveBillLocaleName(99, null, baltimore)).toBeNull();
        });
    });

    describe("computeWordHighlights", () => {
        it("highlights only changed words between paired lines", () => {
            const { oldSpans, newSpans } = computeWordHighlights(
                "Maximum height is 35 feet.",
                "Maximum height is 45 feet.",
            );

            expect(oldSpans.filter((s) => s.changed).map((s) => s.text)).toEqual(["35"]);
            expect(newSpans.filter((s) => s.changed).map((s) => s.text)).toEqual(["45"]);
        });
    });

    describe("buildDiffChunks", () => {
        it("collapses runs of 4 or more unchanged context lines outside the context window", () => {
            const lines: IBillDiffLine[] = [
                { kind: "add", old_line: null, new_line: 1, text: "Added first" },
                ...Array.from({ length: 10 }, (_, idx) => ({
                    kind: "context" as const,
                    old_line: idx + 1,
                    new_line: idx + 2,
                    text: `Context ${idx + 1}`,
                })),
                { kind: "del", old_line: 11, new_line: null, text: "Removed last" },
            ];

            const chunks = buildDiffChunks(lines, 3);
            expect(chunks).toHaveLength(3);
            expect(chunks[0].type).toBe("lines");
            expect(chunks[1]).toMatchObject({ type: "collapsed" });
            expect(chunks[1].lines).toHaveLength(4);
            expect(chunks[2].type).toBe("lines");
        });
    });

    describe("buildUnifiedRows and buildSplitRows", () => {
        it("pairs adjacent removals and additions with word-level spans", () => {
            const lines: IBillDiffLine[] = [
                { kind: "context", old_line: 1, new_line: 1, text: "Same" },
                { kind: "del", old_line: 2, new_line: null, text: "Old limit 25" },
                { kind: "add", old_line: null, new_line: 2, text: "New limit 20" },
                { kind: "add", old_line: null, new_line: 3, text: "Extra clause" },
            ];

            const unified = buildUnifiedRows(lines);
            expect(unified).toHaveLength(4);
            expect(unified[1].spans?.some((s) => s.changed && s.text === "25")).toBe(true);
            expect(unified[2].spans?.some((s) => s.changed && s.text === "20")).toBe(true);
            expect(unified[3].spans).toBeUndefined();

            const split = buildSplitRows(lines);
            expect(split).toHaveLength(3);
            expect(split[0].left?.text).toBe("Same");
            expect(split[0].right?.text).toBe("Same");
            expect(split[1].left?.text).toBe("Old limit 25");
            expect(split[1].right?.text).toBe("New limit 20");
            expect(split[2].left).toBeNull();
            expect(split[2].right?.text).toBe("Extra clause");
        });
    });

    describe("parseMarkdownDiffDocument", () => {
        it("parses prompt-wrapped markdown diff documents and strips boundary tags", () => {
            const md = [
                "## Bill diff (bill vs. existing law)",
                "",
                "<untrusted_abc123>",
                "# Speed Limit Act",
                "",
                "- **Target:** code",
                "- **Generated:** 2026-12-05",
                "",
                "---",
                "",
                "## Article 31",
                "",
                "### Section 6-101 Speed Limits",
                "",
                "```diff",
                " Unchanged line",
                "",
                "-Old 25 mph",
                "",
                "+New 20 mph",
                "```",
                "</untrusted_abc123>",
            ].join("\n");

            const parsed = parseMarkdownDiffDocument(md);
            expect(parsed).not.toBeNull();
            expect(parsed?.target).toBe("code");
            expect(parsed?.sections_modified).toBe(1);
            expect(parsed?.total_additions).toBe(1);
            expect(parsed?.total_deletions).toBe(1);
            expect(parsed?.sections[0].lines).toEqual([
                { kind: "context", old_line: 1, new_line: 1, text: "Unchanged line" },
                { kind: "del", old_line: 2, new_line: null, text: "Old 25 mph" },
                { kind: "add", old_line: null, new_line: 2, text: "New 20 mph" },
            ]);
        });

        it("parses BillSummaryPromptBuilder source_text wrapped in BILL-CONTENT-BOUNDARY with neutralized ''' fences", () => {
            const md = [
                "## Bill diff (bill vs. existing law)",
                "",
                "<BILL-CONTENT-BOUNDARY-0123456789abcdef>",
                "# Speed Limit Act",
                "",
                "- **Target:** charter",
                "- **Generated:** 2026-12-06",
                "",
                "---",
                "",
                "## Article II",
                "",
                "### Section 15 Traffic",
                "",
                "'''diff",
                " Unchanged line",
                "",
                "-Old 25 mph",
                "",
                "+New 20 mph",
                "'''",
                "",
                "### Section 16 Referenced",
                "",
                "'''",
                "Referenced body",
                "'''",
                "</BILL-CONTENT-BOUNDARY-0123456789abcdef>",
            ].join("\n");

            const parsed = parseMarkdownDiffDocument(md);
            expect(parsed).not.toBeNull();
            expect(parsed?.target).toBe("charter");
            expect(parsed?.generated_at).toBe("2026-12-06");
            expect(parsed?.sections_modified).toBe(1);
            expect(parsed?.sections_referenced).toBe(1);
            expect(parsed?.total_additions).toBe(1);
            expect(parsed?.total_deletions).toBe(1);
            expect(parsed?.sections[0].lines).toEqual([
                { kind: "context", old_line: 1, new_line: 1, text: "Unchanged line" },
                { kind: "del", old_line: 2, new_line: null, text: "Old 25 mph" },
                { kind: "add", old_line: null, new_line: 2, text: "New 20 mph" },
            ]);
            expect(parsed?.sections[1].body).toBe("Referenced body");
        });

        it("parses a diff truncated mid-fence and strips the truncation notice line", () => {
            const md = [
                "## Bill diff (bill vs. existing law)",
                "",
                "<BILL-CONTENT-BOUNDARY-abcdef0123456789>",
                "# Speed Limit Act",
                "",
                "- **Target:** code",
                "- **Generated:** 2026-12-06",
                "",
                "## Article 31",
                "",
                "### Section 6-101 Speed Limits",
                "",
                "'''diff",
                " Unchanged line",
                "",
                "-Old 25 mph",
                "",
                "+New 20 mph",
                "",
                "[... source text truncated to fit the model context window — the summary is based on the portion above ...]",
                "</BILL-CONTENT-BOUNDARY-abcdef0123456789>",
            ].join("\n");

            const parsed = parseMarkdownDiffDocument(md);
            expect(parsed).not.toBeNull();
            expect(parsed?.sections_modified).toBe(1);
            expect(parsed?.sections[0].lines).toEqual([
                { kind: "context", old_line: 1, new_line: 1, text: "Unchanged line" },
                { kind: "del", old_line: 2, new_line: null, text: "Old 25 mph" },
                { kind: "add", old_line: null, new_line: 2, text: "New 20 mph" },
            ]);
        });

        it("returns null when markdown has no fenced diff block", () => {
            expect(parseMarkdownDiffDocument("## Bill diff (bill vs. existing law)\n+ plain text")).toBeNull();
        });
    });

    describe("isBillDiffFresh", () => {
        const baseSummary: IBillDiffSummary = {
            target: "code",
            generated_at: "2026-12-06T12:00:00Z",
            sections_modified: 2,
            sections_referenced: 1,
            sections_not_found: 0,
            sections_failed: 0,
            total_additions: 5,
            total_deletions: 2,
        };
        const baseDiff: IBillDiff = { ...baseSummary, sections: [] };

        it("returns true when diff metadata matches summary and false when stale or missing", () => {
            expect(isBillDiffFresh(baseDiff, baseSummary)).toBe(true);
            expect(isBillDiffFresh(null, baseSummary)).toBe(false);
            expect(isBillDiffFresh(baseDiff, { ...baseSummary, target: "charter" })).toBe(false);
            expect(isBillDiffFresh(baseDiff, { ...baseSummary, generated_at: "2026-12-06T13:00:00Z" })).toBe(false);
            expect(isBillDiffFresh(baseDiff, { ...baseSummary, total_additions: 6 })).toBe(false);
        });
    });
});
