import React from "react";
import { fireEvent, render, screen } from "@testing-library/react-native";

import { LegislationDiffViewer } from "../../src/components/LegislationDiffViewer";
import type { BillDiff } from "../../src/types/bill";

const makeDiff = (overrides: Partial<BillDiff> = {}): BillDiff => ({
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
            key: "0-art-31-6-101",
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

describe("LegislationDiffViewer (mobile)", () => {
    it("renders unified diff and expands collapsed unchanged lines", () => {
        render(<LegislationDiffViewer diff={makeDiff()} />);

        expect(screen.getByTestId("mobile-legislation-diff-viewer")).toBeTruthy();
        expect(screen.getByTestId("mobile-diff-table-unified")).toBeTruthy();

        const gapBtn = screen.getByTestId("mobile-diff-expand-gap-gap-0");
        expect(screen.queryByText(/Context line 6/)).toBeNull();

        fireEvent.press(gapBtn);
        expect(screen.getByText(/Context line 6/)).toBeTruthy();
    });

    it("shows non-modified admin sections collapsed by default", () => {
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

        expect(screen.getByText("Not found")).toBeTruthy();
        expect(screen.queryByText(/not matched in the law corpus/i)).toBeNull();
    });

    it("collapses newly added non-modified sections when diff updates while mounted", () => {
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

        expect(screen.getByText("Not found")).toBeTruthy();
        expect(screen.queryByText(/not matched in the law corpus/i)).toBeNull();
    });

    it("formats code target according to swayLocaleName", () => {
        const { rerender } = render(
            <LegislationDiffViewer diff={makeDiff()} swayLocaleName="congress-congress-united_states" />,
        );
        expect(screen.getByText("1 section amended against the U.S. Code")).toBeTruthy();

        rerender(<LegislationDiffViewer diff={makeDiff()} swayLocaleName="maryland-maryland-united_states" />);
        expect(screen.getByText("1 section amended against the Maryland Code")).toBeTruthy();

        rerender(<LegislationDiffViewer diff={makeDiff()} swayLocaleName="baltimore-maryland-united_states" />);
        expect(screen.getByText("1 section amended against the City Code")).toBeTruthy();

        rerender(<LegislationDiffViewer diff={makeDiff()} />);
        expect(screen.getByText("1 section amended against existing law")).toBeTruthy();
    });
});
