import { act, fireEvent, render, screen } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";
import type { sway } from "sway";

const routerReload = vi.fn<(...args: unknown[]) => void>();
const usePageMock = vi.fn<() => { props: Partial<sway.IPageProps> }>();

vi.mock("@inertiajs/react", () => ({
    router: { reload: (...args: unknown[]) => routerReload(...args) },
    usePage: () => usePageMock(),
}));

import BillCreatorDiffSection from "app/frontend/components/admin/creator/BillCreatorDiffSection";

const adminSummary: sway.IBillDiffSummary = {
    target: "charter",
    generated_at: "2026-12-05",
    sections_modified: 1,
    sections_referenced: 1,
    sections_not_found: 1,
    sections_failed: 0,
    total_additions: 3,
    total_deletions: 1,
};

describe("BillCreatorDiffSection", () => {
    beforeEach(() => {
        routerReload.mockReset();
        usePageMock.mockReturnValue({ props: {} });
    });

    it("shows an empty notice when no diff file exists yet", () => {
        render(<BillCreatorDiffSection billId={10} summary={null} />);
        expect(screen.getByTestId("admin-bill-diff-empty")).toHaveTextContent(/No diff file is available/i);
    });

    it("opens the diff modal and lazily requests bill_diff when the admin clicks View diff", () => {
        render(
            <BillCreatorDiffSection
                billId={10}
                summary={adminSummary}
                diff={null}
                swayLocaleName="baltimore-maryland-united_states"
            />,
        );

        const section = screen.getByTestId("admin-bill-diff-section");
        expect(section).toHaveTextContent("1 section amended against the City Charter");
        expect(section).toHaveTextContent("1 referenced");
        expect(section).toHaveTextContent("1 not found");
        expect(screen.queryByTestId("legislation-diff-modal")).not.toBeInTheDocument();

        fireEvent.click(screen.getByTestId("admin-bill-diff-open"));

        expect(screen.getByTestId("legislation-diff-modal")).toBeInTheDocument();
        expect(routerReload).toHaveBeenCalledWith(
            expect.objectContaining({ only: ["bill_diff", "bill_diff_summary"] }),
        );
    });

    it("falls back to the Charter without a Baltimore locale and resolves bill.sway_locale_id against sway_locales", () => {
        const baltimore = { id: 1, name: "baltimore-maryland-united_states" } as sway.ISwayLocale;
        const maryland = { id: 2, name: "maryland-maryland-united_states" } as sway.ISwayLocale;

        const { rerender } = render(<BillCreatorDiffSection billId={10} summary={adminSummary} diff={null} />);
        expect(screen.getByTestId("admin-bill-diff-section")).toHaveTextContent(
            "1 section amended against the Charter",
        );

        usePageMock.mockReturnValue({
            props: {
                bill: { sway_locale_id: 2 } as sway.IBill,
                sway_locale: baltimore,
                sway_locales: [baltimore, maryland],
            },
        });
        rerender(<BillCreatorDiffSection billId={10} summary={{ ...adminSummary, target: "code" }} diff={null} />);
        expect(screen.getByTestId("admin-bill-diff-section")).toHaveTextContent(
            "1 section amended against the Maryland Code",
        );
    });

    it("always refetches on open and hides stale bill_diff while loading after regeneration", () => {
        const staleDiff: sway.IBillDiff = {
            ...adminSummary,
            generated_at: "2026-12-01",
            sections: [
                {
                    key: "0-old",
                    article: "Article 1",
                    title: "Old Section",
                    status: "modified",
                    additions: 1,
                    deletions: 0,
                    body: null,
                    lines: [{ kind: "add", old_line: null, new_line: 1, text: "Stale line" }],
                },
            ],
        };

        render(<BillCreatorDiffSection billId={10} summary={adminSummary} diff={staleDiff} />);

        fireEvent.click(screen.getByTestId("admin-bill-diff-open"));

        expect(routerReload).toHaveBeenCalledTimes(1);
        expect(screen.getByTestId("legislation-diff-modal-loading")).toBeInTheDocument();
        expect(screen.queryByText("Stale line")).not.toBeInTheDocument();
    });

    it("shows the error fallback with Retry when reload returns null bill_diff or fails with HTTP/network error", () => {
        type TReloadOpts = {
            onSuccess?: (page: { props: Partial<sway.IPageProps> }) => void;
            onHttpException?: () => boolean | void;
            onNetworkError?: () => boolean | void;
            onFinish?: () => void;
        };

        render(<BillCreatorDiffSection billId={10} summary={adminSummary} diff={null} />);

        routerReload.mockImplementationOnce((rawOpts) => {
            const opts = rawOpts as TReloadOpts;
            opts.onSuccess?.({ props: { bill_diff: null } });
            opts.onFinish?.();
        });
        fireEvent.click(screen.getByTestId("admin-bill-diff-open"));
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();

        routerReload.mockImplementationOnce((rawOpts) => {
            const opts = rawOpts as TReloadOpts;
            expect(opts.onHttpException?.()).toBe(false);
            opts.onFinish?.();
        });
        fireEvent.click(screen.getByRole("button", { name: "Try again" }));
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();

        routerReload.mockImplementationOnce((rawOpts) => {
            const opts = rawOpts as TReloadOpts;
            expect(opts.onNetworkError?.()).toBe(false);
            opts.onFinish?.();
        });
        fireEvent.click(screen.getByRole("button", { name: "Try again" }));
        expect(screen.getByTestId("legislation-diff-modal-error")).toBeInTheDocument();
    });

    it("ignores stale callbacks from a previous bill after switching billId", () => {
        type TReloadOpts = {
            onNetworkError?: () => boolean | void;
            onFinish?: () => void;
        };

        const captured: TReloadOpts[] = [];
        routerReload.mockImplementation((rawOpts) => {
            captured.push(rawOpts as TReloadOpts);
        });

        const { rerender } = render(<BillCreatorDiffSection billId={10} summary={adminSummary} diff={null} />);

        fireEvent.click(screen.getByTestId("admin-bill-diff-open"));
        expect(captured).toHaveLength(1);
        expect(screen.getByTestId("legislation-diff-modal-loading")).toBeInTheDocument();

        // Switch to another bill while bill 10's request is still pending
        rerender(<BillCreatorDiffSection billId={11} summary={adminSummary} diff={null} />);
        expect(screen.queryByTestId("legislation-diff-modal")).not.toBeInTheDocument();

        // Open bill 11 so request 2 starts, then bill 10's stale request errors and finishes
        fireEvent.click(screen.getByTestId("admin-bill-diff-open"));
        expect(captured).toHaveLength(2);

        act(() => {
            expect(captured[0].onNetworkError?.()).toBe(false);
            captured[0].onFinish?.();
        });

        expect(screen.getByTestId("legislation-diff-modal-loading")).toBeInTheDocument();
        expect(screen.queryByTestId("legislation-diff-modal-error")).not.toBeInTheDocument();
    });
});
