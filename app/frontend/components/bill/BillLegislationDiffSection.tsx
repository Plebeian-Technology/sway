import { usePage } from "@inertiajs/react";
import { FileDiff } from "lucide-react";
import React from "react";
import type { sway } from "sway";

import { cn } from "@/lib/utils";
import LegislationDiffModal from "app/frontend/components/bill/LegislationDiffModal";
import { useLazyBillDiff } from "app/frontend/components/bill/useLazyBillDiff";
import { Button } from "app/frontend/components/ui/button";
import { Card, CardContent } from "app/frontend/components/ui/card";
import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";
import { formatLawTarget, resolveBillLocaleName } from "app/frontend/sway_utils/legislationDiff";

interface IProps {
    billId: number;
    billTitle?: string;
    summary?: sway.IBillDiffSummary | null;
    diff?: sway.IBillDiff | null;
    swayLocaleName?: string | null;
    variant?: "default" | "ballot" | "banner" | "cornerstore" | "monochrome" | "service-manual" | "swiss-grid";
    className?: string;
}

const BillLegislationDiffSection: React.FC<IProps> = ({
    billId,
    billTitle: billTitleProp,
    summary: summaryProp,
    diff: diffProp,
    swayLocaleName: swayLocaleNameProp,
    variant = "default",
    className,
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
        billId,
        summary,
        diff,
    });

    if (!summary || summary.sections_modified === 0) {
        return null;
    }

    const summaryMeta = (
        <span className="flex flex-wrap items-center gap-x-2 gap-y-0.5 text-sm text-muted-foreground">
            <span>
                {PARITY_COPY.bill.legislationDiff.sectionsAmended(summary.sections_modified)} against{" "}
                {formatLawTarget(summary.target, swayLocaleName)}
            </span>
            {(summary.total_additions > 0 || summary.total_deletions > 0) && (
                <span className="inline-flex items-center gap-1.5 font-mono text-xs font-semibold tabular-nums">
                    <span className="text-success">+{summary.total_additions}</span>
                    <span className="text-destructive">-{summary.total_deletions}</span>
                </span>
            )}
        </span>
    );

    const launchButton = (
        <Button
            type="button"
            variant="outline"
            onClick={handleOpen}
            data-testid="bill-legislation-diff-open"
            className="min-h-[44px] cursor-pointer gap-2 sm:min-h-9"
        >
            <FileDiff className="size-4 shrink-0" aria-hidden="true" />
            <span>{PARITY_COPY.bill.legislationDiff.viewButton}</span>
        </Button>
    );

    const modal = (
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
        />
    );

    const triggerRow = (
        <div className="flex flex-wrap items-center justify-between gap-3">
            {summaryMeta}
            {launchButton}
        </div>
    );

    if (variant === "ballot") {
        return (
            <>
                <section className={cn("bal-section", className)} data-testid="bill-legislation-diff-section">
                    <h2 className="bal-sectionlabel">{PARITY_COPY.bill.legislationDiff.heading}</h2>
                    <div className="pt-2">{triggerRow}</div>
                </section>
                {modal}
            </>
        );
    }

    if (variant === "banner") {
        return (
            <>
                <section className={cn("bn-section", className)} data-testid="bill-legislation-diff-section">
                    <div className="bn-eyebrow">{PARITY_COPY.bill.legislationDiff.heading}</div>
                    <div className="pt-2">{triggerRow}</div>
                </section>
                {modal}
            </>
        );
    }

    if (variant === "cornerstore") {
        return (
            <>
                <div className={cn("cs-card cs-card--wide", className)} data-testid="bill-legislation-diff-section">
                    <h2 className="cs-card__title">{PARITY_COPY.bill.legislationDiff.heading}</h2>
                    <div className="pt-2">{triggerRow}</div>
                </div>
                {modal}
            </>
        );
    }

    if (variant === "monochrome") {
        return (
            <>
                <section className={cn("mcb-section", className)} data-testid="bill-legislation-diff-section">
                    <h2 className="mcb-sectionlabel">{PARITY_COPY.bill.legislationDiff.heading}</h2>
                    <div className="pt-2">{triggerRow}</div>
                </section>
                {modal}
            </>
        );
    }

    if (variant === "service-manual") {
        return (
            <>
                <section className={cn("smb-section", className)} data-testid="bill-legislation-diff-section">
                    <h2 className="smb-sectionlabel">{PARITY_COPY.bill.legislationDiff.heading}</h2>
                    <div className="pt-2">{triggerRow}</div>
                </section>
                {modal}
            </>
        );
    }

    if (variant === "swiss-grid") {
        return (
            <>
                <section className={cn("sgb-row", className)} data-testid="bill-legislation-diff-section">
                    <h2 className="sgb-index">{PARITY_COPY.bill.legislationDiff.heading}</h2>
                    <div className="sgb-content">{triggerRow}</div>
                </section>
                {modal}
            </>
        );
    }

    return (
        <>
            <Card className={cn("bg-card/95", className)} data-testid="bill-legislation-diff-section">
                <CardContent className="flex flex-col gap-3 py-4">
                    <h2 className="text-xl font-black text-foreground">{PARITY_COPY.bill.legislationDiff.heading}</h2>
                    {triggerRow}
                </CardContent>
            </Card>
            {modal}
        </>
    );
};

export default BillLegislationDiffSection;
