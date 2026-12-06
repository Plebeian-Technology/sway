import React from "react";
import { fireEvent, render, screen, waitFor } from "@testing-library/react-native";

const mockApiGet = jest.fn();
jest.mock("../../src/api/client", () => ({
    apiClient: { get: (...args: unknown[]) => mockApiGet(...args) },
}));

import { BillLegislationDiffSection } from "../../src/components/BillLegislationDiffSection";
import type { BillDiff, BillDiffSummary } from "../../src/types/bill";

const summary: BillDiffSummary = {
    target: "code",
    generated_at: "2026-12-05",
    sections_modified: 1,
    sections_referenced: 0,
    sections_not_found: 0,
    sections_failed: 0,
    total_additions: 1,
    total_deletions: 1,
};

const fullDiff: BillDiff = {
    ...summary,
    sections: [
        {
            key: "0-art-1-sec-1",
            article: "Article 1",
            title: "1-1 Title",
            status: "modified",
            additions: 1,
            deletions: 1,
            body: null,
            lines: [
                { kind: "del", old_line: 1, new_line: null, text: "Old text" },
                { kind: "add", old_line: null, new_line: 1, text: "New text" },
            ],
        },
    ],
};

describe("BillLegislationDiffSection (mobile)", () => {
    beforeEach(() => {
        mockApiGet.mockReset();
    });

    it("renders nothing when no modified diff exists", () => {
        const { toJSON } = render(<BillLegislationDiffSection billId={1} summary={null} />);
        expect(toJSON()).toBeNull();
    });

    it("opens the diff modal on button press, lazily fetches /bills/:id/diff, and closes cleanly", async () => {
        mockApiGet.mockResolvedValueOnce(fullDiff);

        render(<BillLegislationDiffSection billId={42} billTitle="Speed Limit Act" summary={summary} />);

        expect(mockApiGet).not.toHaveBeenCalled();
        expect(screen.queryByTestId("mobile-legislation-diff-sheet")).toBeNull();

        fireEvent.press(screen.getByTestId("mobile-bill-legislation-diff-open"));

        await waitFor(() => {
            expect(mockApiGet).toHaveBeenCalledWith(
                "/bills/42/diff",
                expect.objectContaining({ signal: expect.any(AbortSignal) }),
            );
            expect(screen.getByTestId("mobile-legislation-diff-sheet")).toBeTruthy();
            expect(screen.getByTestId("mobile-legislation-diff-viewer")).toBeTruthy();
        });

        fireEvent.press(screen.getByTestId("mobile-legislation-diff-sheet-close"));
        expect(screen.queryByTestId("mobile-legislation-diff-sheet")).toBeNull();
    });

    it("shows the error fallback with Retry when /bills/:id/diff returns null or fails", async () => {
        mockApiGet.mockResolvedValueOnce(null);

        render(<BillLegislationDiffSection billId={42} billTitle="Speed Limit Act" summary={summary} />);

        fireEvent.press(screen.getByTestId("mobile-bill-legislation-diff-open"));

        await waitFor(() => {
            expect(screen.getByTestId("mobile-legislation-diff-sheet-error")).toBeTruthy();
        });

        mockApiGet.mockRejectedValueOnce(new Error("network down"));
        fireEvent.press(screen.getByText("Try again"));

        await waitFor(() => {
            expect(screen.getByTestId("mobile-legislation-diff-sheet-error")).toBeTruthy();
            expect(mockApiGet).toHaveBeenCalledTimes(2);
        });
    });

    it("aborts in-flight requests when billId changes or unmounts", async () => {
        let capturedSignal: AbortSignal | undefined;
        mockApiGet.mockImplementationOnce((_path: string, opts?: { signal?: AbortSignal }) => {
            capturedSignal = opts?.signal;
            return new Promise(() => {});
        });

        const { rerender, unmount } = render(<BillLegislationDiffSection billId={42} summary={summary} />);

        fireEvent.press(screen.getByTestId("mobile-bill-legislation-diff-open"));
        await waitFor(() => expect(capturedSignal).toBeDefined());
        expect(capturedSignal?.aborted).toBe(false);

        rerender(<BillLegislationDiffSection billId={43} summary={summary} />);
        expect(capturedSignal?.aborted).toBe(true);

        let secondSignal: AbortSignal | undefined;
        mockApiGet.mockImplementationOnce((_path: string, opts?: { signal?: AbortSignal }) => {
            secondSignal = opts?.signal;
            return new Promise(() => {});
        });
        fireEvent.press(screen.getByTestId("mobile-bill-legislation-diff-open"));
        await waitFor(() => expect(secondSignal).toBeDefined());

        unmount();
        expect(secondSignal?.aborted).toBe(true);
    });

    it("threads swayLocaleName and uses loaded diff counts in LegislationDiffSheet header when diff differs from summary", async () => {
        const freshDiff: BillDiff = {
            ...fullDiff,
            target: "code",
            sections_modified: 4,
            total_additions: 15,
            total_deletions: 6,
        };
        mockApiGet.mockResolvedValueOnce(freshDiff);

        render(
            <BillLegislationDiffSection
                billId={42}
                billTitle="Federal Act"
                summary={summary}
                swayLocaleName="congress-congress-united_states"
            />,
        );

        expect(screen.getByText("1 section amended against the U.S. Code")).toBeTruthy();

        fireEvent.press(screen.getByTestId("mobile-bill-legislation-diff-open"));

        await waitFor(() => {
            expect(screen.getByTestId("mobile-legislation-diff-sheet")).toBeTruthy();
            expect(screen.getByText("4 sections amended against the U.S. Code")).toBeTruthy();
            expect(screen.getByText("+15")).toBeTruthy();
            expect(screen.getByText("-6")).toBeTruthy();
        });
    });
});
