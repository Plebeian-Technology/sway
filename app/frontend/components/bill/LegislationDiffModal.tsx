import { LoaderCircle } from "lucide-react";
import React from "react";

import LegislationDiffViewer from "app/frontend/components/bill/LegislationDiffViewer";
import { Button } from "app/frontend/components/ui/button";
import {
    Dialog,
    DialogContent,
    DialogDescription,
    DialogFooter,
    DialogHeader,
    DialogTitle,
} from "app/frontend/components/ui/dialog";
import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";
import { formatLawTarget, type IBillDiff, type IBillDiffSummary } from "app/frontend/sway_utils/legislationDiff";

interface IProps {
    open: boolean;
    onOpenChange: (open: boolean) => void;
    summary: IBillDiffSummary;
    diff: IBillDiff | null | undefined;
    loading: boolean;
    loadError: boolean;
    onRetry: () => void;
    billTitle?: string;
    swayLocaleName?: string | null;
    showAdminStatuses?: boolean;
}

const LegislationDiffModal: React.FC<IProps> = ({
    open,
    onOpenChange,
    summary,
    diff,
    loading,
    loadError,
    onRetry,
    billTitle,
    swayLocaleName,
    showAdminStatuses = false,
}) => {
    const headerSummary = diff ?? summary;
    const targetName = formatLawTarget(headerSummary.target, swayLocaleName);

    return (
        <Dialog open={open} onOpenChange={onOpenChange}>
            <DialogContent
                className="flex max-h-[90vh] w-[calc(100vw-2rem)] flex-col overflow-hidden p-0 sm:max-h-[85vh] sm:max-w-5xl"
                data-testid="legislation-diff-modal"
            >
                <DialogHeader className="shrink-0 border-b border-border px-4 py-4 pr-12 sm:px-6">
                    <DialogTitle>{PARITY_COPY.bill.legislationDiff.heading}</DialogTitle>
                    {billTitle && <p className="truncate text-xs font-medium text-muted-foreground">{billTitle}</p>}
                    <DialogDescription className="flex flex-wrap items-center gap-x-2 gap-y-1 text-xs text-muted-foreground">
                        <span>
                            {PARITY_COPY.bill.legislationDiff.sectionsAmended(headerSummary.sections_modified)} against{" "}
                            {targetName}
                        </span>
                        {(headerSummary.total_additions > 0 || headerSummary.total_deletions > 0) && (
                            <span className="inline-flex items-center gap-1.5 font-mono font-semibold tabular-nums">
                                <span className="text-success">+{headerSummary.total_additions}</span>
                                <span className="text-destructive">-{headerSummary.total_deletions}</span>
                            </span>
                        )}
                    </DialogDescription>
                </DialogHeader>

                <div
                    className="min-h-0 flex-1 overflow-y-auto px-4 py-4 scroll-py-4 sm:px-6"
                    data-testid="legislation-diff-modal-body"
                >
                    {loading && !diff && (
                        <output
                            className="flex items-center justify-center gap-2.5 py-12 text-sm text-muted-foreground"
                            aria-live="polite"
                            data-testid="legislation-diff-modal-loading"
                        >
                            <LoaderCircle className="size-4 animate-spin" aria-hidden="true" />
                            <span>{PARITY_COPY.bill.legislationDiff.loading}</span>
                        </output>
                    )}

                    {!loading && (loadError || !diff) && (
                        <div
                            className="flex flex-col items-center justify-center gap-3 py-12 text-center"
                            role="alert"
                            data-testid="legislation-diff-modal-error"
                        >
                            <p className="text-sm text-muted-foreground">
                                {PARITY_COPY.bill.legislationDiff.loadError}
                            </p>
                            <Button type="button" variant="outline" size="sm" onClick={onRetry}>
                                {PARITY_COPY.bill.legislationDiff.retry}
                            </Button>
                        </div>
                    )}

                    {!loadError && diff && (
                        <LegislationDiffViewer
                            diff={diff}
                            swayLocaleName={swayLocaleName}
                            showAdminStatuses={showAdminStatuses}
                            hideSummaryCount
                        />
                    )}
                </div>

                <DialogFooter className="shrink-0 border-t border-border px-4 py-3 sm:justify-end sm:px-6">
                    <Button
                        type="button"
                        variant="outline"
                        onClick={() => onOpenChange(false)}
                        className="min-h-[44px] w-full sm:min-h-9 sm:w-auto"
                        data-testid="legislation-diff-modal-close"
                    >
                        {PARITY_COPY.bill.legislationDiff.close}
                    </Button>
                </DialogFooter>
            </DialogContent>
        </Dialog>
    );
};

export default LegislationDiffModal;
