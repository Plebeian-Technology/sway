import { Badge } from "app/frontend/components/ui/badge";
import { Progress } from "app/frontend/components/ui/progress";
import BillCreatorPipelineStatusBadge from "app/frontend/components/admin/creator/BillCreatorPipelineStatusBadge";
import FeatureInfo from "app/frontend/components/admin/creator/FeatureInfo";
import { STAGE_DISPLAY_NAMES } from "app/frontend/components/admin/creator/pipeline-controls/stages";
import type { ILegislationPipelineRun } from "app/frontend/components/admin/creator/pipeline-controls/types";
import { PHASE_LABELS } from "app/frontend/components/admin/creator/pipeline-progress/constants";

interface IProps {
    run: ILegislationPipelineRun | null;
    liveRun: ILegislationPipelineRun | null;
}

const stageKey = (stage: string) => (stage === "summarize" ? "summarize-bill" : stage.replaceAll("_", "-"));

const StageProgress: React.FC<{ run: ILegislationPipelineRun; historical?: boolean }> = ({ run, historical }) => {
    const stage =
        run.current_stage ??
        run.pipeline_run_stages?.findLast((row) =>
            historical
                ? row.started_at || row.status === "failed" || row.status === "succeeded"
                : row.status === "running",
        )?.stage_name;
    const key = stage && stageKey(stage);
    const { stages_completed, stages_total, current_stage_processed, current_stage_total } = run.progress ?? {};
    const hasBillProgress =
        typeof current_stage_processed === "number" &&
        typeof current_stage_total === "number" &&
        current_stage_total > 0;
    const requests = run.request_traffic
        ?.filter((row) => stageKey(row.stage) === key)
        .reduce((sum, row) => sum + row.requests, 0);
    const bills = run.pipeline_run_bills?.length;
    return (
        <div className="flex flex-wrap items-baseline gap-x-4 gap-y-1 text-sm text-muted-foreground tabular-nums">
            {key && (
                <span className="font-semibold text-foreground">
                    {historical ? "Last stage" : "Current stage"}: {STAGE_DISPLAY_NAMES[key] ?? stage}
                </span>
            )}
            {typeof stages_total === "number" && stages_total > 0 && (
                <span>
                    {stages_completed} of {stages_total} stages complete
                </span>
            )}
            {hasBillProgress ? (
                <span>
                    {current_stage_processed} of {current_stage_total} bills in this stage
                </span>
            ) : (
                <>
                    {!!requests && (
                        <span>
                            {requests} source {requests === 1 ? "request" : "requests"}
                        </span>
                    )}
                    {!!bills && (
                        <span>
                            {bills} {bills === 1 ? "bill" : "bills"} in this run
                        </span>
                    )}
                </>
            )}
        </div>
    );
};

// @lat: [[pipeline-progress-panel#Why the active bar and the selected result are separate]]
const PipelineProgressHeader: React.FC<IProps> = ({ run, liveRun }) => {
    const historical = run !== null && run.id !== liveRun?.id;
    const currentPercent = liveRun ? liveRun.progress?.percent : 0;
    const endpoint = historical ? run.progress?.percent : undefined;
    const status = run && (
        <>
            {run.abandoned ? (
                <Badge data-testid="pipeline-abandoned-badge" variant="stamp" tone="warning">
                    Abandoned
                </Badge>
            ) : (
                <BillCreatorPipelineStatusBadge status={run.status} scope="global" />
            )}
            <FeatureInfo note="pipeline.statusBadge" />
            {run.status === "running" && !!run.errors?.length && (
                <Badge variant="stamp" tone="warning">
                    {run.errors.length} bill error(s)
                </Badge>
            )}
            {!run.abandoned && run.phase && (
                <span
                    data-testid="pipeline-phase"
                    className="break-words text-xs font-semibold uppercase tracking-widest text-muted-foreground"
                >
                    {PHASE_LABELS[run.phase] ?? run.phase}
                </span>
            )}
        </>
    );

    return (
        <>
            <div className="flex flex-col gap-2">
                <div className="flex flex-wrap items-center gap-2">
                    <h3 className="text-xs font-semibold uppercase tracking-widest">Pipeline progress</h3>
                    <span className="text-sm font-medium">
                        {liveRun ? `Active run #${liveRun.id}` : "No active run"}
                    </span>
                    {liveRun && !historical && status}
                    {liveRun && (historical || !run) && (
                        <span className="text-sm text-muted-foreground">
                            {liveRun.status === "queued" ? "Queued" : (liveRun.bill_external_id ?? "All bills")}
                            {liveRun.sway_locale_id && ` · Locale #${liveRun.sway_locale_id}`}
                        </span>
                    )}
                    <strong className="ml-auto tabular-nums">
                        {typeof currentPercent === "number" ? `${currentPercent}%` : "—"}
                    </strong>
                </div>
                <Progress
                    aria-label="Active pipeline progress"
                    value={currentPercent ?? null}
                    data-testid="pipeline-progress-bar"
                />
                {liveRun && <StageProgress run={liveRun} />}
            </div>
            {historical && (
                <div className="flex flex-col gap-2 border-t border-border-soft pt-3">
                    <div className="flex flex-wrap items-center gap-2">
                        <h4 className="text-sm font-semibold">Selected run #{run.id}</h4>
                        {status}
                        {typeof endpoint === "number" && (
                            <strong className="ml-auto text-sm tabular-nums">
                                {run.abandoned ? "Stopped" : "Ended"} at {endpoint}%
                            </strong>
                        )}
                    </div>
                    <StageProgress run={run} historical />
                </div>
            )}
        </>
    );
};

export default PipelineProgressHeader;
