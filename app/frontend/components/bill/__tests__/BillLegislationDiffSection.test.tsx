import { act, fireEvent, render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { sway } from "sway";

const routerReload = vi.fn<(...args: unknown[]) => void>();
const usePageMock = vi.fn<() => { props: Partial<sway.IPageProps> }>();

vi.mock("@inertiajs/react", () => ({
    router: { reload: (...args: unknown[]) => routerReload(...args) },
    usePage: () => usePageMock(),
}));

import BillLegislationDiffSection from "app/frontend/components/bill/BillLegislationDiffSection";
import LegislationDiffModal from "app/frontend/components/bill/LegislationDiffModal";

const summary: sway.IBillDiffSummary = {
    target: "code",
    generated_at: "2026-12-05",
    sections_modified: 1,
    sections_referenced: 0,
    sections_not_found: 0,
    sections_failed: 0,
    total_additions: 1,
    total_deletions: 1,
};

const fullDiff: sway.IBillDiff = {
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

describe("BillLegislationDiffSection", () => {
    beforeEach(() => {
        routerReload.mockReset();
        usePageMock.mockReturnValue({ props: {} });
    });

    it("renders nothing when no modified diff exists", () => {
        const { container } = render(<BillLegislationDiffSection billId={1} summary={null} />);
        expect(container.firstChild).toBeNull();
    });

    it("opens the diff modal on button click and lazily requests bill_diff via Inertia partial reload", () => {
        usePageMock.mockReturnValue({ props: { bill_diff_summary: summary, bill_diff: null } });

        render(<BillLegislationDiffSection billId={42} />);

        expect(screen.queryByTestId("legislation-diff-modal")).not.toBeInTheDocument();

        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));

        expect(screen.getByTestId("legislation-diff-modal")).toBeInTheDocument();
        expect(routerReload).toHaveBeenCalledWith(
            expect.objectContaining({ only: ["bill_diff", "bill_diff_summary"] }),
        );
    });

    it("renders the diff viewer inside the modal without reloading when bill_diff is already present, and closes cleanly", () => {
        render(<BillLegislationDiffSection billId={42} summary={summary} diff={fullDiff} variant="monochrome" />);

        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));

        expect(routerReload).not.toHaveBeenCalled();
        expect(screen.getByTestId("legislation-diff-modal")).toBeInTheDocument();
        expect(screen.getByTestId("legislation-diff-viewer")).toBeInTheDocument();
        expect(screen.getByText(/Old/)).toBeInTheDocument();

        fireEvent.click(screen.getByTestId("legislation-diff-modal-close"));
        expect(screen.queryByTestId("legislation-diff-modal")).not.toBeInTheDocument();
    });

    it("shows the error fallback with Retry on HTTP exception, network error, or null bill_diff response", () => {
        usePageMock.mockReturnValue({ props: { bill_diff_summary: summary, bill_diff: null } });

        type TReloadOpts = {
            only?: string[];
            onSuccess?: (page: { props: Partial<sway.IPageProps> }) => void;
            onHttpException?: () => boolean | void;
            onNetworkError?: () => boolean | void;
            onFinish?: () => void;
        };

        render(<BillLegislationDiffSection billId={42} />);

        routerReload.mockImplementationOnce((rawOpts) => {
            const opts = rawOpts as TReloadOpts;
            expect(opts.onHttpException?.()).toBe(false);
            opts.onFinish?.();
        });
        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();

        routerReload.mockImplementationOnce((rawOpts) => {
            const opts = rawOpts as TReloadOpts;
            expect(opts.onNetworkError?.()).toBe(false);
            opts.onFinish?.();
        });
        fireEvent.click(screen.getByRole("button", { name: "Try again" }));
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();

        routerReload.mockImplementationOnce((rawOpts) => {
            const opts = rawOpts as TReloadOpts;
            opts.onSuccess?.({ props: { bill_diff: null } });
            opts.onFinish?.();
        });
        fireEvent.click(screen.getByRole("button", { name: "Try again" }));
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();
        expect(routerReload).toHaveBeenCalledTimes(3);
    });

    it("ignores out-of-order stale reload callbacks and clears loadError when billId changes or a fresh diff arrives", () => {
        type TReloadOpts = {
            only?: string[];
            onSuccess?: (page: { props: Partial<sway.IPageProps> }) => void;
            onNetworkError?: () => boolean | void;
            onFinish?: () => void;
        };

        const captured: TReloadOpts[] = [];
        routerReload.mockImplementation((rawOpts) => {
            captured.push(rawOpts as TReloadOpts);
        });

        const { rerender } = render(<BillLegislationDiffSection billId={42} summary={summary} diff={null} />);

        // First request stays in flight
        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));
        expect(captured).toHaveLength(1);
        expect(screen.getByTestId("legislation-diff-modal-loading")).toBeInTheDocument();

        // Close and reopen to trigger a newer request while the first is still pending
        fireEvent.click(screen.getByTestId("legislation-diff-modal-close"));
        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));
        expect(captured).toHaveLength(2);

        // Stale request 1 fails and finishes after request 2 started
        act(() => {
            expect(captured[0].onNetworkError?.()).toBe(false);
            captured[0].onFinish?.();
        });

        // Newer request 2 is still loading and not clobbered by request 1's error/finish
        expect(screen.getByTestId("legislation-diff-modal-loading")).toBeInTheDocument();
        expect(screen.queryByTestId("legislation-diff-modal-error")).not.toBeInTheDocument();

        // Request 2 fails so loadError becomes true
        act(() => {
            expect(captured[1].onNetworkError?.()).toBe(false);
            captured[1].onFinish?.();
        });
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();

        // Closing and reopening once a fresh diff arrives clears loadError without reloading
        fireEvent.click(screen.getByTestId("legislation-diff-modal-close"));
        rerender(<BillLegislationDiffSection billId={42} summary={summary} diff={fullDiff} />);
        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));
        expect(routerReload).toHaveBeenCalledTimes(2);
        expect(screen.queryByTestId("legislation-diff-modal-error")).not.toBeInTheDocument();
        expect(screen.getByTestId("legislation-diff-viewer")).toBeInTheDocument();

        // Put bill 42 into an error state again, then switch billId to 43 with a fresh diff
        fireEvent.click(screen.getByTestId("legislation-diff-modal-close"));
        rerender(<BillLegislationDiffSection billId={42} summary={summary} diff={null} />);
        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));
        act(() => {
            expect(captured[2].onNetworkError?.()).toBe(false);
            captured[2].onFinish?.();
        });
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();

        rerender(<BillLegislationDiffSection billId={43} summary={summary} diff={fullDiff} />);
        expect(screen.queryByTestId("legislation-diff-modal")).not.toBeInTheDocument();

        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));
        expect(screen.queryByTestId("legislation-diff-modal-error")).not.toBeInTheDocument();
        expect(screen.getByTestId("legislation-diff-viewer")).toBeInTheDocument();
    });

    it("refetches bill_diff and hides the prior bill's diff when billId changes with the same pageProps.bill_diff reference", () => {
        usePageMock.mockReturnValue({ props: { bill_diff_summary: summary, bill_diff: fullDiff } });

        const { rerender } = render(<BillLegislationDiffSection billId={42} />);

        // Simulate a partial reload rotating the featured bill while Inertia retains the prior bill's bill_diff reference
        rerender(<BillLegislationDiffSection billId={43} />);

        fireEvent.click(screen.getByTestId("bill-legislation-diff-open"));

        expect(routerReload).toHaveBeenCalledTimes(1);
        expect(routerReload).toHaveBeenCalledWith(
            expect.objectContaining({ only: ["bill_diff", "bill_diff_summary"] }),
        );
        expect(screen.getByTestId("legislation-diff-modal")).toBeInTheDocument();
        expect(screen.getByTestId("legislation-diff-modal-loading")).toBeInTheDocument();
        expect(screen.queryByTestId("legislation-diff-viewer")).not.toBeInTheDocument();
        expect(screen.queryByText(/Old/)).not.toBeInTheDocument();
    });

    it("threads swayLocaleName from page props to format the law target", () => {
        usePageMock.mockReturnValue({
            props: {
                bill_diff_summary: summary,
                bill_diff: fullDiff,
                sway_locale: { name: "congress-congress-united_states" } as sway.ISwayLocale,
            },
        });

        render(<BillLegislationDiffSection billId={42} />);

        expect(screen.getByTestId("bill-legislation-diff-section")).toHaveTextContent(
            "1 section amended against the U.S. Code",
        );
    });

    it("resolves bill.sway_locale_id against sway_locales instead of mislabeling with a different active sway_locale", () => {
        const baltimore = { id: 1, name: "baltimore-maryland-united_states" } as sway.ISwayLocale;
        const maryland = { id: 2, name: "maryland-maryland-united_states" } as sway.ISwayLocale;
        const congress = { id: 3, name: "congress-congress-united_states" } as sway.ISwayLocale;

        usePageMock.mockReturnValue({
            props: {
                bill: { sway_locale_id: 2 } as sway.IBill,
                bill_diff_summary: summary,
                bill_diff: fullDiff,
                sway_locale: baltimore,
                sway_locales: [baltimore, maryland, congress],
            },
        });

        const { rerender } = render(<BillLegislationDiffSection billId={42} />);
        expect(screen.getByTestId("bill-legislation-diff-section")).toHaveTextContent(
            "1 section amended against the Maryland Code",
        );

        usePageMock.mockReturnValue({
            props: {
                bill: { sway_locale_id: 3 } as sway.IBill,
                bill_diff_summary: summary,
                bill_diff: fullDiff,
                sway_locale: baltimore,
                sway_locales: [baltimore, maryland, congress],
            },
        });
        rerender(<BillLegislationDiffSection billId={42} />);
        expect(screen.getByTestId("bill-legislation-diff-section")).toHaveTextContent(
            "1 section amended against the U.S. Code",
        );

        usePageMock.mockReturnValue({
            props: {
                bill: { sway_locale_id: 99 } as sway.IBill,
                bill_diff_summary: summary,
                bill_diff: fullDiff,
                sway_locale: baltimore,
                sway_locales: [baltimore, maryland],
            },
        });
        rerender(<BillLegislationDiffSection billId={42} />);
        expect(screen.getByTestId("bill-legislation-diff-section")).toHaveTextContent(
            "1 section amended against existing law",
        );
    });

    it("uses loaded diff counts and target in LegislationDiffModal header when diff differs from summary", () => {
        const freshDiff: sway.IBillDiff = {
            ...fullDiff,
            target: "charter",
            sections_modified: 3,
            total_additions: 12,
            total_deletions: 4,
        };

        render(
            <LegislationDiffModal
                open
                onOpenChange={vi.fn<(open: boolean) => void>()}
                summary={summary}
                diff={freshDiff}
                loading={false}
                loadError={false}
                onRetry={vi.fn<() => void>()}
                swayLocaleName="baltimore-maryland-united_states"
            />,
        );

        const modal = screen.getByTestId("legislation-diff-modal");
        expect(modal).toHaveTextContent("3 sections amended against the City Charter");
        expect(modal).toHaveTextContent("+12");
        expect(modal).toHaveTextContent("-4");
    });
});
