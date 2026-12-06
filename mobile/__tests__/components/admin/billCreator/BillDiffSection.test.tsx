import React from "react";
import { fireEvent, render, screen, waitFor } from "@testing-library/react-native";

const mockApiGet = jest.fn();
jest.mock("../../../../src/api/client", () => ({
    apiClient: { get: (...args: unknown[]) => mockApiGet(...args) },
}));

const baltimore = { id: 7, name: "baltimore-maryland-united_states" };
const maryland = { id: 8, name: "maryland-maryland-united_states" };
const congress = { id: 9, name: "congress-congress-united_states" };
let mockBootstrap: Record<string, unknown> | null = {
    locale: baltimore,
    sway_locales: [baltimore, maryland, congress],
};
jest.mock("../../../../src/state/BootstrapContext", () => ({
    useBootstrap: () => ({ bootstrap: mockBootstrap }),
}));

import BillDiffSection from "../../../../src/components/admin/billCreator/BillDiffSection";
import type { BillDiff, BillDiffSummary } from "../../../../src/types/bill";

const summary: BillDiffSummary = {
    target: "charter",
    generated_at: "2026-12-05",
    sections_modified: 1,
    sections_referenced: 0,
    sections_not_found: 1,
    sections_failed: 0,
    total_additions: 2,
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
            additions: 2,
            deletions: 1,
            body: null,
            lines: [
                { kind: "del", old_line: 1, new_line: null, text: "Old text" },
                { kind: "add", old_line: null, new_line: 1, text: "New text" },
            ],
        },
        {
            key: "1-unresolved-9-9",
            article: "Unresolved References",
            title: "9-9",
            status: "section_not_found",
            additions: 0,
            deletions: 0,
            body: null,
            lines: [],
        },
    ],
};

describe("BillDiffSection (mobile admin)", () => {
    beforeEach(() => {
        mockApiGet.mockReset();
        mockBootstrap = {
            locale: baltimore,
            sway_locales: [baltimore, maryland, congress],
        };
    });

    it("renders an empty state when no diff summary is present", () => {
        render(<BillDiffSection billId={7} data={{}} refresh={jest.fn()} />);
        expect(screen.getByTestId("mobile-admin-bill-diff-empty")).toBeTruthy();
    });

    it("opens the admin diff modal on button press, fetches admin bill diff, and displays admin statuses", async () => {
        mockApiGet.mockResolvedValueOnce({ bill_diff: fullDiff });

        render(<BillDiffSection billId={7} data={{ bill_diff_summary: summary }} refresh={jest.fn()} />);

        expect(screen.queryByTestId("mobile-admin-legislation-diff-sheet")).toBeNull();
        fireEvent.press(screen.getByTestId("mobile-admin-bill-diff-open"));

        await waitFor(() => {
            expect(mockApiGet).toHaveBeenCalledWith(
                "/admin/bill_creator/7/summary?bill_diff=1",
                expect.objectContaining({ signal: expect.any(AbortSignal) }),
            );
            expect(screen.getByTestId("mobile-admin-legislation-diff-sheet")).toBeTruthy();
            expect(screen.getByTestId("mobile-legislation-diff-viewer")).toBeTruthy();
            expect(screen.getByText("Not found")).toBeTruthy();
        });
    });

    it("always refetches on open, shows error fallback when bill_diff is null, and aborts on billId change", async () => {
        mockApiGet.mockResolvedValueOnce({ bill_diff: fullDiff });
        const { rerender } = render(
            <BillDiffSection billId={7} data={{ bill_diff_summary: summary }} refresh={jest.fn()} />,
        );

        fireEvent.press(screen.getByTestId("mobile-admin-bill-diff-open"));
        await waitFor(() => expect(screen.getByTestId("mobile-legislation-diff-viewer")).toBeTruthy());

        fireEvent.press(screen.getByTestId("mobile-admin-legislation-diff-sheet-close"));

        const regeneratedSummary: BillDiffSummary = { ...summary, generated_at: "2026-12-06" };
        rerender(<BillDiffSection billId={7} data={{ bill_diff_summary: regeneratedSummary }} refresh={jest.fn()} />);

        mockApiGet.mockResolvedValueOnce({ bill_diff: null });
        fireEvent.press(screen.getByTestId("mobile-admin-bill-diff-open"));

        await waitFor(() => {
            expect(mockApiGet).toHaveBeenCalledTimes(2);
            expect(screen.getByTestId("mobile-admin-legislation-diff-sheet-error")).toBeTruthy();
        });

        let capturedSignal: AbortSignal | undefined;
        mockApiGet.mockImplementationOnce((_path: string, opts?: { signal?: AbortSignal }) => {
            capturedSignal = opts?.signal;
            return new Promise(() => {});
        });
        fireEvent.press(screen.getByText("Try again"));
        await waitFor(() => expect(capturedSignal).toBeDefined());

        rerender(<BillDiffSection billId={8} data={{ bill_diff_summary: regeneratedSummary }} refresh={jest.fn()} />);
        expect(capturedSignal?.aborted).toBe(true);
    });

    it("resolves bill.sway_locale_id against bootstrap.sway_locales instead of reading data.sway_locale", () => {
        const dataForLocale = (swayLocaleId: number) => ({
            bill: {
                id: 7,
                external_id: "25-0007",
                title: "Highway Act",
                sway_locale_id: swayLocaleId,
            },
            bill_diff_summary: { ...summary, target: "code" },
        });

        const { rerender } = render(<BillDiffSection billId={7} data={dataForLocale(8)} refresh={jest.fn()} />);

        expect(screen.getByText("1 section amended against the Maryland Code")).toBeTruthy();

        rerender(<BillDiffSection billId={7} data={dataForLocale(999)} refresh={jest.fn()} />);

        expect(screen.getByText("1 section amended against existing law")).toBeTruthy();
    });
});
