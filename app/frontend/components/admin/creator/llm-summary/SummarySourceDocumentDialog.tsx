import { usePage } from "@inertiajs/react";
import { useMemo, useState } from "react";
import type { sway } from "sway";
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
import { ISummarySourceDocuments } from "app/frontend/components/admin/creator/llm-summary/types";
import { formatDate } from "app/frontend/sway_utils/datetimes";
import { parseMarkdownDiffDocument, resolveBillLocaleName } from "app/frontend/sway_utils/legislationDiff";

export type TSummaryDocumentField = "bill_details" | "source_text" | "citations" | "news";

interface IProps {
    rowKey: string;
    name: string;
    field: TSummaryDocumentField;
    open: boolean;
    onOpenChange: (open: boolean) => void;
    documents: ISummarySourceDocuments | null;
    loading: boolean;
}

const originSentence = (documents: ISummarySourceDocuments | null, loading: boolean): string => {
    if (loading) return "Loading the text.";
    if (documents === null) return "The text could not be loaded.";
    if (documents.origin === "now") return "Rebuilt just now from the bill as it stands.";
    return documents.built_at
        ? `The text the run of ${formatDate(documents.built_at)} sent, byte for byte.`
        : "The text the run sent, byte for byte.";
};

// @lat: [[bill-creator-summary-tab#Why each input opens a modal of its own]]
const SummarySourceDocumentDialog: React.FC<IProps> = ({
    rowKey,
    name,
    field,
    open,
    onOpenChange,
    documents,
    loading,
}) => {
    const text = documents === null ? null : documents[field];
    const pageProps = usePage<sway.IPageProps & { bill?: { sway_locale_id?: number | null } }>()?.props;
    const swayLocaleName = resolveBillLocaleName(
        pageProps?.bill?.sway_locale_id,
        pageProps?.sway_locales,
        pageProps?.sway_locale,
    );
    const parsedDiff = useMemo(() => (field === "source_text" ? parseMarkdownDiffDocument(text) : null), [field, text]);
    const [viewMode, setViewMode] = useState<"diff" | "raw">("diff");
    const showFormattedDiff = parsedDiff !== null && viewMode === "diff";

    return (
        <Dialog open={open} onOpenChange={onOpenChange}>
            <DialogContent
                className={`max-h-[90vh] w-[calc(100vw-2rem)] overflow-y-auto p-4 sm:max-h-[85vh] sm:p-6 ${
                    showFormattedDiff ? "sm:max-w-5xl" : "sm:max-w-3xl"
                }`}
                data-testid={`summary-source-document-dialog-${rowKey}`}
            >
                <DialogHeader>
                    <div className="flex flex-wrap items-center justify-between gap-2 pr-6">
                        <DialogTitle>{name}</DialogTitle>
                        {!loading && parsedDiff !== null && (
                            <fieldset
                                aria-label="Document view mode"
                                className="m-0 inline-flex items-center overflow-hidden rounded-md border border-border bg-surface-1 p-0"
                            >
                                <button
                                    type="button"
                                    onClick={() => setViewMode("diff")}
                                    aria-pressed={viewMode === "diff"}
                                    data-testid="summary-source-view-diff"
                                    className={`cursor-pointer px-2.5 py-1 text-xs font-medium focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring ${
                                        viewMode === "diff"
                                            ? "bg-card text-foreground"
                                            : "text-muted-foreground hover:text-foreground"
                                    }`}
                                >
                                    Diff
                                </button>
                                <button
                                    type="button"
                                    onClick={() => setViewMode("raw")}
                                    aria-pressed={viewMode === "raw"}
                                    data-testid="summary-source-view-raw"
                                    className={`cursor-pointer border-l border-border px-2.5 py-1 text-xs font-medium focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-inset focus-visible:ring-ring ${
                                        viewMode === "raw"
                                            ? "bg-card text-foreground"
                                            : "text-muted-foreground hover:text-foreground"
                                    }`}
                                >
                                    Raw
                                </button>
                            </fieldset>
                        )}
                    </div>
                    <DialogDescription data-testid="summary-source-document-origin">
                        {originSentence(documents, loading)}
                    </DialogDescription>
                </DialogHeader>
                {loading && (
                    <p className="text-sm text-muted-foreground" data-testid="summary-source-document-loading">
                        Loading the text the model was given…
                    </p>
                )}
                {!loading && documents === null && (
                    <p className="text-sm text-muted-foreground" data-testid="summary-source-document-failed">
                        Could not load the text. Close this and open it again.
                    </p>
                )}
                {!loading && documents !== null && documents.origin === "now" && (
                    <p
                        className="rounded-lg bg-warning/12 p-2 text-sm text-foreground ring-1 ring-warning ring-inset"
                        data-testid="summary-source-document-rebuilt"
                    >
                        No run was recorded for this bill, so this text was rebuilt just now. It is what a run would
                        send today, not what one sent.
                    </p>
                )}
                {!loading && documents !== null && text === null && (
                    <p className="text-sm text-muted-foreground" data-testid="summary-source-document-absent">
                        The prompt carried no {name.toLowerCase()} section at all, so the model read none.
                    </p>
                )}
                {!loading && text !== null && text.trim().length === 0 && (
                    <p className="text-sm text-muted-foreground" data-testid="summary-source-document-empty">
                        The prompt carried a {name.toLowerCase()} section with no text in it.
                    </p>
                )}
                {!loading &&
                    text !== null &&
                    text.trim().length > 0 &&
                    (showFormattedDiff ? (
                        <div className="max-h-[60vh] overflow-y-auto" data-testid="summary-source-document-diff">
                            <LegislationDiffViewer
                                diff={parsedDiff}
                                swayLocaleName={swayLocaleName}
                                showAdminStatuses
                            />
                        </div>
                    ) : (
                        <pre
                            className="max-h-[60vh] overflow-auto rounded-lg bg-muted/30 p-3 font-mono text-xs wrap-break-word whitespace-pre-wrap select-text"
                            data-testid="summary-source-document-text"
                        >
                            {text}
                        </pre>
                    ))}
                <DialogFooter className="flex sm:justify-end">
                    <Button
                        type="button"
                        variant="outline"
                        onClick={() => onOpenChange(false)}
                        className="min-h-[44px] sm:min-h-9 w-full sm:w-auto"
                    >
                        Close
                    </Button>
                </DialogFooter>
            </DialogContent>
        </Dialog>
    );
};

export default SummarySourceDocumentDialog;
