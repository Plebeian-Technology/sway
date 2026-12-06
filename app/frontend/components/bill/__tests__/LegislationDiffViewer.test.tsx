import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";

import LegislationDiffViewer from "app/frontend/components/bill/LegislationDiffViewer";
import type { IBillDiff } from "app/frontend/sway_utils/legislationDiff";

const makeDiff = (overrides: Partial<IBillDiff> = {}): IBillDiff => ({
    target: "code",
    generated_at: "2026-12-05",
    sections_modified: 1,
    sections_referenced: 0,
    sections_not_found: 0,
    sections_failed: 0,
    total_additions: 2,
    total_deletions: 1,
    sections: [
        {
            key: "0-article-31-6-101",
            article: "Article 31",
            title: "6-101 Speed Limits",
            status: "modified",
            additions: 2,
            deletions: 1,
            body: null,
            lines: [
                { kind: "del", old_line: 1, new_line: null, text: "Limit is 25 mph." },
                { kind: "add", old_line: null, new_line: 1, text: "Limit is 20 mph." },
                ...Array.from({ length: 10 }, (_, idx) => ({
                    kind: "context" as const,
                    old_line: idx + 2,
                    new_line: idx + 2,
                    text: `Context line ${idx + 2}`,
                })),
                { kind: "add", old_line: null, new_line: 12, text: "School zone applies." },
            ],
        },
    ],
    ...overrides,
});

describe("LegislationDiffViewer", () => {
    it("renders unified diff with counts, inline highlights, and expandable context gap", () => {
        render(<LegislationDiffViewer diff={makeDiff()} swayLocaleName="baltimore-maryland-united_states" />);

        expect(screen.getByText(/1 section amended against the City Code/i)).toBeInTheDocument();
        expect(screen.getByTestId("diff-table-unified")).toBeInTheDocument();
        expect(screen.getByText("25").tagName).toBe("MARK");
        expect(screen.getByText("20").tagName).toBe("MARK");

        const expandGap = screen.getByTestId("diff-expand-gap-gap-0");
        expect(expandGap).toHaveTextContent("Show 4 unchanged lines");
        expect(screen.queryByText("Context line 6")).not.toBeInTheDocument();

        fireEvent.click(expandGap);
        expect(screen.getByText("Context line 6")).toBeInTheDocument();
    });

    it("switches between unified and split view modes", () => {
        render(<LegislationDiffViewer diff={makeDiff()} />);

        fireEvent.click(screen.getByTestId("diff-mode-split"));
        expect(screen.getByTestId("diff-table-split")).toBeInTheDocument();
        expect(screen.getByTestId("diff-mode-split")).toHaveAttribute("aria-pressed", "true");

        fireEvent.click(screen.getByTestId("diff-mode-unified"));
        expect(screen.getByTestId("diff-table-unified")).toBeInTheDocument();
    });

    it("collapses non-modified admin sections by default and expands them on click", () => {
        const adminDiff = makeDiff({
            sections_not_found: 1,
            sections: [
                ...makeDiff().sections,
                {
                    key: "1-unresolved-9-999",
                    article: "Unresolved References",
                    title: "9-999",
                    status: "section_not_found",
                    additions: 0,
                    deletions: 0,
                    lines: [],
                    body: null,
                },
            ],
        });

        render(<LegislationDiffViewer diff={adminDiff} showAdminStatuses />);

        expect(screen.getByText("Not found")).toBeInTheDocument();
        expect(screen.queryByText(/not matched in the law corpus/i)).not.toBeInTheDocument();

        const unresolvedBtn = screen.getByTestId("diff-section-1-unresolved-9-999").querySelector("button")!;
        fireEvent.click(unresolvedBtn);
        expect(screen.getByText(/not matched in the law corpus/i)).toBeInTheDocument();
    });

    it("applies default collapse rules to newly added sections when diff updates while mounted", () => {
        const initialDiff = makeDiff();
        const { rerender } = render(<LegislationDiffViewer diff={initialDiff} showAdminStatuses />);

        const updatedDiff = makeDiff({
            sections_not_found: 1,
            sections: [
                ...initialDiff.sections,
                {
                    key: "1-new-unresolved",
                    article: "Unresolved References",
                    title: "9-999",
                    status: "section_not_found",
                    additions: 0,
                    deletions: 0,
                    lines: [],
                    body: null,
                },
            ],
        });

        rerender(<LegislationDiffViewer diff={updatedDiff} showAdminStatuses />);

        const newSectionBtn = screen.getByTestId("diff-section-1-new-unresolved").querySelector("button")!;
        expect(newSectionBtn).toHaveAttribute("aria-expanded", "false");
        expect(screen.queryByText(/not matched in the law corpus/i)).not.toBeInTheDocument();
    });

    it("announces added and removed lines to screen readers in unified and split views and styles narrow gap focus ring", () => {
        render(<LegislationDiffViewer diff={makeDiff()} />);

        const unifiedTable = screen.getByTestId("diff-table-unified");
        expect(unifiedTable.querySelectorAll(".sr-only")).toHaveLength(3);
        expect(unifiedTable).toHaveTextContent("Removed:");
        expect(unifiedTable).toHaveTextContent("Added:");

        fireEvent.click(screen.getByTestId("diff-mode-split"));

        const splitTable = screen.getByTestId("diff-table-split");
        expect(splitTable.querySelectorAll(".sr-only")).toHaveLength(3);

        const narrowGapBtn = screen.getByTestId("diff-table-unified-narrow").querySelector("button")!;
        expect(narrowGapBtn.className).toContain("focus-visible:outline-none");
        expect(narrowGapBtn.className).toContain("focus-visible:ring-2");
        expect(narrowGapBtn.className).toContain("focus-visible:ring-ring");
    });

    it("renders a four-column colgroup in split mode even when a section starts with a collapsed context gap", () => {
        const leadingGapDiff = makeDiff({
            total_additions: 1,
            total_deletions: 0,
            sections: [
                {
                    key: "0-leading-gap",
                    article: "Article 31",
                    title: "6-102 Leading Context",
                    status: "modified",
                    additions: 1,
                    deletions: 0,
                    body: null,
                    lines: [
                        ...Array.from({ length: 10 }, (_, idx) => ({
                            kind: "context" as const,
                            old_line: idx + 1,
                            new_line: idx + 1,
                            text: `Leading context ${idx + 1}`,
                        })),
                        { kind: "add", old_line: null, new_line: 11, text: "Added after leading context." },
                    ],
                },
            ],
        });

        render(<LegislationDiffViewer diff={leadingGapDiff} />);

        expect(screen.getByTestId("diff-table-unified").querySelector("colgroup")).toBeNull();

        fireEvent.click(screen.getByTestId("diff-mode-split"));

        const splitTable = screen.getByTestId("diff-table-split");
        const firstCell = splitTable.querySelector("tbody tr:first-child td");
        expect(firstCell).toHaveAttribute("colspan", "4");

        const cols = splitTable.querySelectorAll("colgroup > col");
        expect(cols).toHaveLength(4);
        expect(cols[0]).toHaveClass("w-10");
        expect(cols[1].className).toBe("");
        expect(cols[2]).toHaveClass("w-10");
        expect(cols[3].className).toBe("");
    });

    it("formats code target per swayLocaleName and avoids conflicting gutter background classes in split mode", () => {
        const { rerender } = render(
            <LegislationDiffViewer diff={makeDiff()} swayLocaleName="congress-congress-united_states" />,
        );
        expect(screen.getByText(/1 section amended against the U\.S\. Code/i)).toBeInTheDocument();

        rerender(<LegislationDiffViewer diff={makeDiff()} swayLocaleName="maryland-maryland-united_states" />);
        expect(screen.getByText(/1 section amended against the Maryland Code/i)).toBeInTheDocument();

        rerender(<LegislationDiffViewer diff={makeDiff()} />);
        expect(screen.getByText(/1 section amended against existing law/i)).toBeInTheDocument();

        fireEvent.click(screen.getByTestId("diff-mode-split"));
        const splitTable = screen.getByTestId("diff-table-split");
        const rows = splitTable.querySelectorAll("tbody tr");
        // Row 0 pairs deletion on the left with addition on the right.
        const pairedCells = rows[0].querySelectorAll("td");
        expect(pairedCells[0].className).toContain("bg-destructive/18");
        expect(pairedCells[0].className).not.toContain("bg-destructive/12");
        expect(pairedCells[2].className).toContain("bg-success/18");
        expect(pairedCells[2].className).not.toContain("bg-success/12");

        // Last row has an unpaired addition (null left side).
        const lastRowCells = rows[rows.length - 1].querySelectorAll("td");
        expect(lastRowCells[0].className).toContain("bg-surface-1/60");
        expect(lastRowCells[0].className).not.toContain("bg-destructive");
    });
});
