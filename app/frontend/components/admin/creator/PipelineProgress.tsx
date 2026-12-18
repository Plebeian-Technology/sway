import { useCallback } from "react";
import { useTwoTapConfirm } from "app/frontend/hooks/useTwoTapConfirm";
import {
    usePipelineRunSubscription,
    type PipelineRunSubscriptionState,
} from "app/frontend/hooks/usePipelineRunSubscription";
import { Button } from "app/frontend/components/ui/button";
import FeatureInfo from "app/frontend/components/admin/creator/FeatureInfo";
import type { ILegislationPipelineRun } from "app/frontend/components/admin/creator/pipeline-controls/types";
import { isInFlightRunStatus } from "app/frontend/components/admin/creator/pipeline-controls/stages";
import PipelineProgressHeader from "app/frontend/components/admin/creator/pipeline-progress/PipelineProgressHeader";
import PipelineRunningDetail from "app/frontend/components/admin/creator/pipeline-progress/PipelineRunningDetail";
import PipelineErrorsAccordion from "app/frontend/components/admin/creator/pipeline-progress/PipelineErrorsAccordion";
import PipelineTerminalAlerts from "app/frontend/components/admin/creator/pipeline-progress/PipelineTerminalAlerts";
import PipelineRequestTraffic from "app/frontend/components/admin/creator/pipeline-progress/PipelineRequestTraffic";

interface IProps {
    run: ILegislationPipelineRun | null;
    activeRun?: ILegislationPipelineRun | null;
    // @lat: [[pipeline-progress-panel#Why pickedBillId is threaded through to PipelineTerminalAlerts]]
    pickedBillId: string;
    // @lat: [[pipeline-progress-panel#Why subscription is optional, with a fallback connection]]
    subscription?: PipelineRunSubscriptionState;
    // @lat: [[pipeline-progress-panel#Why onCancelRun is required, not optional]]
    onCancelRun: (runId: number) => void;
}

// @lat: [[pipeline-progress-panel#Why the panel updates via PipelineRunChannel, and how cancel works]]
const PipelineProgress: React.FC<IProps> = ({ run, activeRun, pickedBillId, subscription, onCancelRun }) => {
    // @lat: [[pipeline-progress-panel#Why isInFlight uses an allow-list]]
    const isInFlight = isInFlightRunStatus(run?.status);
    const candidate = isInFlight ? run : activeRun;
    const liveRun = candidate && !candidate.abandoned && isInFlightRunStatus(candidate.status) ? candidate : null;

    // @lat: [[pipeline-progress-panel#Why subscription is optional, with a fallback connection]]
    const fallback = usePipelineRunSubscription(
        subscription === undefined ? (liveRun?.remote_run_id ?? run?.remote_run_id ?? null) : null,
        ["legislation_pipeline_run", "active_legislation_pipeline_run"],
        liveRun !== null && liveRun.id !== run?.id,
    );
    const { connected: isSubscribed } = subscription ?? fallback;
    const { confirming, arm, disarm } = useTwoTapConfirm();

    const handleCancelClick = useCallback(() => {
        if (!run) return;
        if (confirming) {
            disarm();
            onCancelRun(run.id);
            return;
        }
        arm();
    }, [confirming, run, arm, disarm, onCancelRun]);

    const header = <PipelineProgressHeader run={run} liveRun={liveRun} />;
    if (!run) {
        return (
            <div
                data-testid="pipeline-progress"
                className="flex flex-col gap-3 rounded-xl border-neo border-border-strong bg-card p-4 shadow-neo"
            >
                {header}
                {!liveRun && (
                    <p className="text-sm text-muted-foreground">
                        Select stages and click <span className="font-semibold">Run pipeline</span> to start.
                    </p>
                )}
            </div>
        );
    }

    // @lat: [[pipeline-progress-panel#Why the destructured run fields all have defaults]]
    const {
        status,
        processed = null,
        total = null,
        phase = null,
        current_bill_external_id = null,
        errors = [],
        queued = [],
    } = run;
    // @lat: [[pipeline-progress-panel#Why cancellable checks the shared non-terminal list]]
    const cancellable = isInFlight;
    // @lat: [[pipeline-progress-panel#Why isAbandoned is kept in step with RunConflictBanner]]
    const isAbandoned = run.abandoned === true;

    return (
        <div
            data-testid="pipeline-progress"
            className="flex flex-col gap-4 rounded-xl border-neo border-border-strong bg-card p-4 shadow-neo"
        >
            {header}

            {isAbandoned && (
                <div className="flex items-start gap-1.5">
                    <p data-testid="pipeline-abandoned-notice" className="text-sm text-muted-foreground">
                        This run stopped without finishing. Clear it to start a new run.
                    </p>
                    <FeatureInfo note="pipeline.abandonedNotice" />
                </div>
            )}

            {liveRun?.id === run.id && (current_bill_external_id || queued.length > 0) && (
                <PipelineRunningDetail currentBillExternalId={current_bill_external_id} queued={queued} />
            )}

            {errors.length > 0 && <PipelineErrorsAccordion errors={errors} status={status} />}

            <PipelineTerminalAlerts
                run={run}
                processed={processed}
                total={total}
                phase={phase}
                pickedBillId={pickedBillId}
            />

            <PipelineRequestTraffic rows={run.request_traffic ?? []} />

            <div className="flex flex-wrap items-center gap-3">
                {cancellable && (
                    <span className="inline-flex items-center gap-1.5">
                        <Button
                            type="button"
                            size="sm"
                            variant={confirming ? "destructive" : "outline"}
                            onClick={handleCancelClick}
                            data-testid="btn-cancel-pipeline"
                            className="min-h-[44px]"
                        >
                            {/* @lat: [[pipeline-progress-panel#Why the Cancel button reuses the same endpoint for a live run and an abandoned one]] */}
                            {confirming
                                ? isAbandoned
                                    ? "Tap again to clear"
                                    : "Tap again to cancel"
                                : isAbandoned
                                  ? "Clear this run"
                                  : "Cancel run"}
                        </Button>
                        <FeatureInfo note="pipeline.cancelRunProgress" />
                    </span>
                )}
                {!isSubscribed && liveRun && (
                    <span className="text-xs italic text-muted-foreground">
                        Live updates paused — refreshing on poll.
                    </span>
                )}
            </div>
        </div>
    );
};

export default PipelineProgress;
