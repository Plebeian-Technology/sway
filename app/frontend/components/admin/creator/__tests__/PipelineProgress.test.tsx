import { fireEvent, render, screen, within } from "@testing-library/react";
import { beforeEach, describe, expect, it, vi } from "vitest";

// Held as its own reference rather than read back off the mocked module, so the
// assertion that this panel never calls it names a plain function.
const routerDelete = vi.hoisted(() => vi.fn<(...args: unknown[]) => void>());

vi.mock("@inertiajs/react", async (importActual) => {
    const actual = (await importActual()) as Record<string, unknown>;
    return { ...actual, router: { delete: routerDelete, reload: vi.fn<() => void>() } };
});

vi.mock("app/frontend/hooks/usePipelineRunSubscription", () => ({
    usePipelineRunSubscription: vi.fn<() => { connected: boolean; downgraded: boolean; lastDisconnectedAt: unknown }>(
        () => ({
            connected: true,
            downgraded: false,
            lastDisconnectedAt: null,
        }),
    ),
}));

import PipelineProgress from "app/frontend/components/admin/creator/PipelineProgress";
import {
    PHASE_52_NON_TERMINAL_STATUSES,
    PHASE_52_STAGE_STATUSES,
} from "app/frontend/components/admin/creator/pipeline-controls/stages";
import type { ILegislationPipelineRun } from "app/frontend/components/admin/creator/pipeline-controls/types";
import { formatDateTime } from "app/frontend/sway_utils/datetimes";

// The shell's cancel handler. Every render passes it, because the panel is not
// allowed to send the DELETE itself — see the describe at the bottom of this
// file.
const onCancelRun = vi.fn<(runId: number) => void>();

beforeEach(() => {
    onCancelRun.mockClear();
    routerDelete.mockClear();
});

const baseRun: ILegislationPipelineRun = {
    id: 1,
    remote_run_id: "abc",
    status: "running",
    processed: 0,
    total: null,
    current_bill_external_id: null,
    phase: null,
    eta_seconds: null,
    errors: [],
    queued: [],
    bills_updated: null,
    error_message: null,
    current_stage: null,
    bill_id: null,
    bill_external_id: null,
    download_missing_assets: null,
    started_at: null,
    completed_at: null,
    kind: null,
    parent_run_id: null,
    origin: null,
};

describe("PipelineProgress outbound requests", () => {
    it("shows provider and stage counts, health, and retry time for a finished run", () => {
        const retryAt = "2026-12-12T12:10:00Z";
        const run: ILegislationPipelineRun = {
            ...baseRun,
            status: "partial",
            request_traffic: [
                {
                    provider: "legistar",
                    stage: "fetch-bills",
                    requests: 4,
                    cache_hits: 2,
                    deferred_downloads: 1,
                    health: "paused",
                    retry_at: retryAt,
                },
            ],
        };

        render(<PipelineProgress run={run} pickedBillId="" onCancelRun={onCancelRun} />);

        const table = within(screen.getByRole("table", { name: "Legislative source requests" }));
        const row = within(table.getByRole("row", { name: /Legistar/ }));
        expect(row.getAllByRole("cell").map((cell) => cell.textContent)).toEqual([
            "Legistar",
            "Fetch bills",
            "4",
            "2",
            "1",
            "Paused",
            formatDateTime(retryAt),
        ]);
        expect(row.getByText(formatDateTime(retryAt))).toHaveAttribute("datetime", retryAt);
    });

    it("omits the outbound request table when the run has no recorded traffic", () => {
        render(<PipelineProgress run={baseRun} pickedBillId="" onCancelRun={onCancelRun} />);

        expect(screen.queryByRole("table", { name: "Legislative source requests" })).not.toBeInTheDocument();
    });
});

describe("PipelineProgress — cancellable predicate", () => {
    // @lat: [[partial-reload-poll-lists#Partial reload poll lists#What the run-conflict banner counts as finished]]

    it.each(["queued", "running"])("renders cancel button for status=%s", (status) => {
        render(
            <PipelineProgress
                run={{ ...baseRun, status: status as ILegislationPipelineRun["status"] }}
                pickedBillId=""
                onCancelRun={onCancelRun}
            />,
        );
        expect(screen.queryByTestId("btn-cancel-pipeline")).toBeInTheDocument();
    });

    it.each(PHASE_52_STAGE_STATUSES)("renders cancel button for per-stage status=%s", (status) => {
        render(<PipelineProgress run={{ ...baseRun, status }} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(screen.queryByTestId("btn-cancel-pipeline")).toBeInTheDocument();
    });

    it.each(["completed", "succeeded", "partial", "failed", "cancelled"] as const)(
        "hides cancel button for terminal status=%s",
        (status) => {
            render(<PipelineProgress run={{ ...baseRun, status }} pickedBillId="" onCancelRun={onCancelRun} />);
            expect(screen.queryByTestId("btn-cancel-pipeline")).not.toBeInTheDocument();
        },
    );

    it("PHASE_52_NON_TERMINAL_STATUSES is the union the predicate uses", () => {
        expect(PHASE_52_NON_TERMINAL_STATUSES).toEqual(["queued", "running", ...PHASE_52_STAGE_STATUSES]);
    });
});

describe("PipelineProgress — the first render after a redirect", () => {
    // @lat: [[pipeline-run-optional-progress-fields#The crash this prevents]]
    const serverSentRun = {
        id: 2,
        remote_run_id: "def",
        status: "running",
        bills_updated: null,
        error_message: null,
        current_stage: null,
        bill_id: null,
        bill_external_id: null,
        download_missing_assets: null,
        started_at: null,
        completed_at: null,
        kind: null,
        parent_run_id: null,
        origin: null,
    } as unknown as ILegislationPipelineRun;

    it("renders when the live progress fields are absent", () => {
        render(<PipelineProgress run={serverSentRun} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(screen.queryByTestId("btn-cancel-pipeline")).toBeInTheDocument();
    });
});

describe("PipelineProgress — an unrecognised status reads as not running", () => {
    // isTerminalRunStatus/isInFlightRunStatus are separate allow-lists, not complements — an
    // unrecognized status used to fall through `!isTerminal` and still draw the progress UI.
    const unknownStatus = "some_future_status" as unknown as ILegislationPipelineRun["status"];

    it("keeps the active bar empty for an unrecognised status", () => {
        render(
            <PipelineProgress run={{ ...baseRun, status: unknownStatus }} pickedBillId="" onCancelRun={onCancelRun} />,
        );
        expect(screen.getByRole("progressbar")).toHaveAttribute("aria-valuenow", "0");
    });

    it("does not claim live updates are paused-but-polling for an unrecognised status", () => {
        render(
            <PipelineProgress
                run={{ ...baseRun, status: unknownStatus }}
                pickedBillId=""
                subscription={{ connected: false, downgraded: false, lastDisconnectedAt: null }}
                onCancelRun={onCancelRun}
            />,
        );
        expect(screen.queryByText(/refreshing on poll/i)).not.toBeInTheDocument();
    });
});

// The Cancel DELETE used to bypass the unsaved-changes dialog that every other exit uses —
// RunConflictBanner had the same bug fixed already; this was its missed sibling.
describe("PipelineProgress — cancelling goes through the shell, not straight to the server", () => {
    const cancelButton = () => screen.getByTestId("btn-cancel-pipeline");

    it("hands the run id up on the second tap instead of sending the request", () => {
        render(<PipelineProgress run={baseRun} pickedBillId="" onCancelRun={onCancelRun} />);

        fireEvent.click(cancelButton());
        fireEvent.click(cancelButton());

        expect(onCancelRun).toHaveBeenCalledWith(baseRun.id);
        expect(routerDelete).not.toHaveBeenCalled();
    });

    // The two-tap confirm still belongs to this panel. One tap arms it and asks
    // nothing of the shell, so a stray click cannot cancel a run.
    it("asks for nothing on the first tap", () => {
        render(<PipelineProgress run={baseRun} pickedBillId="" onCancelRun={onCancelRun} />);

        fireEvent.click(cancelButton());

        expect(onCancelRun).not.toHaveBeenCalled();
    });
});

describe("Pipeline progress and run selection", () => {
    const progress = {
        percent: 38,
        stages_completed: 1,
        stages_total: 4,
        current_stage_processed: 6,
        current_stage_total: 12,
    };
    const active: ILegislationPipelineRun = {
        ...baseRun,
        current_stage: "extract_text",
        status: "extracting_text",
        progress,
    };
    const historical: ILegislationPipelineRun = {
        ...baseRun,
        id: 7,
        current_stage: "clean-testimony",
        status: "cancelled",
        progress: { ...progress, percent: 65 },
    };
    const bar = () => screen.getByRole("progressbar", { name: "Active pipeline progress" });
    const panel = () => screen.getByTestId("pipeline-progress");

    it("keeps the bar empty before the first run and after a finished run", () => {
        const { rerender } = render(<PipelineProgress run={null} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(bar()).toHaveAttribute("aria-valuenow", "0");
        expect(panel()).toHaveTextContent("No active run");
        rerender(<PipelineProgress run={historical} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(bar()).toHaveAttribute("aria-valuenow", "0");
        expect(panel()).toHaveTextContent("Selected run #7");
        expect(panel()).toHaveTextContent("Ended at 65%");
        expect(panel()).toHaveTextContent("Last stage: Process testimony");
        expect(panel()).not.toHaveTextContent("0 of ? bills");
    });

    it("shows the server percentage once and identifies stage and bill counts", () => {
        render(<PipelineProgress run={active} activeRun={active} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(bar()).toHaveAttribute("aria-valuenow", "38");
        expect(panel()).toHaveTextContent("38%");
        expect(panel()).toHaveTextContent("Extract text");
        expect(panel()).toHaveTextContent("1 of 4 stages complete");
        expect(panel()).toHaveTextContent("6 of 12 bills");
        expect(panel()).not.toHaveTextContent("Selected run");
    });

    it("keeps the active bar independent of a pinned past run", () => {
        render(<PipelineProgress run={historical} activeRun={active} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(bar()).toHaveAttribute("aria-valuenow", "38");
        expect(panel()).toHaveTextContent("Active run #1");
        expect(panel()).toHaveTextContent("Selected run #7");
        expect(panel()).toHaveTextContent("Ended at 65%");
        expect(panel()).toHaveTextContent("Last stage: Process testimony");
        expect(screen.queryByTestId("btn-cancel-pipeline")).toBeNull();
    });

    it("keeps abandoned progress separate from the empty bar and offers Clear", () => {
        render(
            <PipelineProgress
                run={{ ...active, abandoned: true, status: "running", phase: "extracting" }}
                pickedBillId=""
                onCancelRun={onCancelRun}
            />,
        );
        expect(bar()).toHaveAttribute("aria-valuenow", "0");
        expect(screen.getByTestId("pipeline-abandoned-badge")).toHaveTextContent("Abandoned");
        expect(screen.queryByTestId("pipeline-phase")).toBeNull();
        expect(panel()).not.toHaveTextContent("Running");
        expect(panel()).toHaveTextContent("Stopped at 38%");
        expect(panel()).not.toHaveTextContent(/resum/i);
        expect(screen.getByTestId("btn-cancel-pipeline")).toHaveTextContent("Clear this run");
    });

    it("keeps live progress visible when the selected locale has no run", () => {
        render(<PipelineProgress run={null} activeRun={active} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(bar()).toHaveAttribute("aria-valuenow", "38");
        expect(panel()).toHaveTextContent("Active run #1");
        expect(panel()).not.toHaveTextContent("No active run");
    });

    it("returns to an empty bar when the same run succeeds and keeps the endpoint", () => {
        const { rerender } = render(<PipelineProgress run={active} pickedBillId="" onCancelRun={onCancelRun} />);
        const finished = {
            ...active,
            status: "succeeded" as const,
            progress: { ...progress, percent: 100, stages_completed: 4 },
        };
        rerender(<PipelineProgress run={finished} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(bar()).toHaveAttribute("aria-valuenow", "0");
        expect(panel()).toHaveTextContent("Ended at 100%");
        expect(panel()).toHaveTextContent("Last stage: Extract text");
        expect(panel()).not.toHaveTextContent("All bills processed successfully");
    });

    it("does not invent counts or a percentage from legacy fields while progress is unavailable", () => {
        render(
            <PipelineProgress
                run={{ ...baseRun, processed: 5, total: 5, eta_seconds: 60 }}
                pickedBillId=""
                onCancelRun={onCancelRun}
            />,
        );
        expect(bar()).not.toHaveAttribute("aria-valuenow");
        expect(panel()).not.toHaveTextContent(/100%|remaining/);
    });

    it("counts only current-stage requests without treating them as bill progress", () => {
        const row = {
            provider: "legistar",
            stage: "fetch-bills",
            requests: 898,
            cache_hits: 0,
            deferred_downloads: 0,
            health: "healthy" as const,
            retry_at: null,
        };
        const run: ILegislationPipelineRun = {
            ...active,
            status: "fetching_bills",
            current_stage: "fetch_bills",
            progress: {
                ...progress,
                percent: 0,
                stages_completed: 0,
                current_stage_processed: null,
                current_stage_total: null,
            },
            request_traffic: [row, { ...row, stage: "fetch-law", requests: 50 }],
            pipeline_run_bills: [
                {
                    bill_external_id: "AB1",
                    title: null,
                    status: "pending",
                    started_at: null,
                    finished_at: null,
                    error_message: null,
                    sort_order: 1,
                },
            ],
        };
        render(<PipelineProgress run={run} pickedBillId="" onCancelRun={onCancelRun} />);
        expect(bar()).toHaveAttribute("aria-valuenow", "0");
        expect(panel()).toHaveTextContent("898 source requests");
        expect(panel()).toHaveTextContent("1 bill in this run");
        expect(panel()).not.toHaveTextContent("remaining");
    });
});
