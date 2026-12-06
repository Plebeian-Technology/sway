import { usePage } from "@inertiajs/react";
import { FileDiff } from "lucide-react";
import React from "react";
import type { sway } from "sway";

import LegislationDiffModal from "app/frontend/components/bill/LegislationDiffModal";
import { useLazyBillDiff } from "app/frontend/components/bill/useLazyBillDiff";
import { Button } from "app/frontend/components/ui/button";
import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";
import { formatLawTarget, resolveBillLocaleName } from "app/frontend/sway_utils/legislationDiff";

interface IProps {
    billId?: number | null;
    billTitle?: string;
    summary?: sway.IBillDiffSummary | null;
    diff?: sway.IBillDiff | null;
    swayLocaleName?: string | null;
}

const BillCreatorDiffSection: React.FC<IProps> = ({
    billId,
    billTitle: billTitleProp,
    summary: summaryProp,
    diff: diffProp,
    swayLocaleName: swayLocaleNameProp,
}) => {
    const pageProps = usePage<sway.IPageProps & { bill?: { title?: string; sway_locale_id?: number | null } }>().props;
    const summary = summaryProp !== undefined ? summaryProp : pageProps.bill_diff_summary;
    const diff = diffProp !== undefined ? diffProp : pageProps.bill_diff;
    const billTitle = billTitleProp ?? pageProps.bill?.title;
    const swayLocaleName =
        swayLocaleNameProp !== undefined
            ? swayLocaleNameProp
            : resolveBillLocaleName(pageProps.bill?.sway_locale_id, pageProps.sway_locales, pageProps.sway_locale);

    const { isOpen, loading, loadError, visibleDiff, fetchDiff, handleOpen, handleOpenChange } = useLazyBillDiff({
        billId: billId ?? null,
        summary,
        diff,
        alwaysRefetch: true,
    });

    if (!summary) {
        return (
            <p className="text-sm text-muted-foreground" data-testid="admin-bill-diff-empty">
                No diff file is available for this bill yet. Run Generate diffs in the Pipeline tab to build one.
            </p>
        );
    }

    const secondaryParts: string[] = [];
    if (summary.sections_referenced > 0) {
        secondaryParts.push(`${summary.sections_referenced} referenced`);
    }
    if (summary.sections_not_found > 0) {
        secondaryParts.push(`${summary.sections_not_found} not found`);
    }
    if (summary.sections_failed > 0) {
        secondaryParts.push(`${summary.sections_failed} failed`);
    }

    return (
        <>
            <div className="flex flex-wrap items-center justify-between gap-3" data-testid="admin-bill-diff-section">
                <div className="flex min-w-0 flex-wrap items-center gap-x-2.5 gap-y-1 text-sm">
                    <span className="font-medium text-foreground">
                        {PARITY_COPY.bill.legislationDiff.sectionsAmended(summary.sections_modified)} against{" "}
                        {formatLawTarget(summary.target, swayLocaleName)}
                    </span>
                    {(summary.total_additions > 0 || summary.total_deletions > 0) && (
                        <span className="inline-flex items-center gap-1.5 font-mono text-xs font-semibold tabular-nums">
                            <span className="text-success">+{summary.total_additions}</span>
                            <span className="text-destructive">-{summary.total_deletions}</span>
                        </span>
                    )}
                    {secondaryParts.length > 0 && (
                        <span className="text-xs text-muted-foreground">{secondaryParts.join(" · ")}</span>
                    )}
                </div>

                <Button
                    type="button"
                    variant="outline"
                    onClick={handleOpen}
                    data-testid="admin-bill-diff-open"
                    className="min-h-[44px] cursor-pointer gap-2 sm:min-h-9"
                >
                    <FileDiff className="size-4 shrink-0" aria-hidden="true" />
                    <span>{PARITY_COPY.bill.legislationDiff.adminViewButton}</span>
                </Button>
            </div>

            <LegislationDiffModal
                open={isOpen}
                onOpenChange={handleOpenChange}
                summary={summary}
                diff={visibleDiff}
                loading={loading}
                loadError={loadError}
                onRetry={fetchDiff}
                billTitle={billTitle}
                swayLocaleName={swayLocaleName}
                showAdminStatuses
            />
        </>
    );
};

export default BillCreatorDiffSection;
