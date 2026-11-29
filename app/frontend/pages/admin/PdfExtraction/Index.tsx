// @lat: [[pdf-extraction-mutool-ocr-fallback#Admin PDF extraction page]]
import { Link, router } from "@inertiajs/react";
import React from "react";

import { Badge } from "app/frontend/components/ui/badge";
import { Button } from "app/frontend/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "app/frontend/components/ui/card";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "app/frontend/components/ui/table";
import { ROUTES } from "app/frontend/sway_constants";

export interface ITimeRangeOption {
    id: string;
    label: string;
}

export interface IPdfExtractionGroup {
    extractor: string;
    mode: string;
    count: number;
    failed_count: number;
    timed_out_count: number;
    truncated_count: number;
    empty_text_count: number;
    wall_ms_p50: number | null;
    wall_ms_p95: number | null;
    wall_ms_max: number | null;
    pages_total: number;
    ocr_pages_total: number;
    page_count_max: number | null;
    over_cap_count: number;
    seconds_per_ocr_page_p50: number | null;
    seconds_per_ocr_page_p95: number | null;
    seconds_per_render_page_p50: number | null;
    peak_rss_kb_max: number | null;
    cpu_ms_total: number | null;
}

export interface IPdfExtractionSlowestRow {
    id: number;
    extractor: string;
    pdf_path: string;
    mode: string | null;
    outcome: string;
    wall_ms: number;
    page_count: number | null;
    ocr_page_count: number | null;
    peak_rss_kb: number | null;
    truncated: boolean;
    created_at: string;
}

export interface IPdfExtractionMetrics {
    time_range: string;
    time_ranges: ITimeRangeOption[];
    extractor: string | null;
    groups: IPdfExtractionGroup[];
    slowest: IPdfExtractionSlowestRow[];
}

interface IProps {
    pdf_extraction: IPdfExtractionMetrics;
}

const EXTRACTOR_OPTIONS = ["MupdfExtractor", "TestimonyTextExtractor", "TestimonyOcrProbe"] as const;
const DASH = "—";

const isMissing = (value: number | null | undefined): value is null | undefined =>
    value === null || value === undefined;

const formatMsAsSeconds = (ms: number | null | undefined): string =>
    isMissing(ms) ? DASH : `${(ms / 1000).toFixed(2)}s`;

const formatSeconds = (seconds: number | null | undefined): string =>
    isMissing(seconds) ? DASH : `${seconds.toFixed(2)}s`;

const formatCount = (value: number | null | undefined): string => (isMissing(value) ? DASH : value.toLocaleString());

const formatKbAsMb = (kb: number | null | undefined): string => (isMissing(kb) ? DASH : `${(kb / 1024).toFixed(1)} MB`);

const outcomeTone = (outcome: string): "success" | "warning" | "danger" | "neutral" => {
    switch (outcome) {
        case "succeeded":
            return "success";
        case "timed_out":
            return "warning";
        case "failed":
            return "danger";
        default:
            return "neutral";
    }
};

const PdfExtractionIndex: React.FC<IProps> = ({ pdf_extraction }) => {
    const groups = pdf_extraction?.groups ?? [];
    const slowest = pdf_extraction?.slowest ?? [];
    const currentExtractor = pdf_extraction?.extractor ?? null;

    const visitMetrics = (params: { time_range: string; extractor: string | null }) => {
        router.get(
            ROUTES.admin_pdf_extraction,
            {
                time_range: params.time_range,
                extractor: params.extractor || undefined,
            },
            { preserveState: true, preserveScroll: true },
        );
    };

    const handleTimeRangeChange = (rangeId: string) => {
        visitMetrics({ time_range: rangeId, extractor: currentExtractor });
    };

    const handleExtractorChange = (extractor: string | null) => {
        visitMetrics({ time_range: pdf_extraction.time_range, extractor });
    };

    return (
        <div className="mx-auto w-full max-w-6xl space-y-6 px-4 py-6 sm:px-6 overflow-x-hidden">
            <div className="flex flex-col gap-4 sm:flex-row sm:items-center sm:justify-between">
                <div className="space-y-1">
                    <div className="flex items-center gap-2 text-sm text-muted-foreground">
                        <Link href={ROUTES.admin} className="min-h-[44px] inline-flex items-center hover:underline">
                            Admin
                        </Link>
                        <span>/</span>
                        <span className="font-medium text-foreground">PDF Extraction</span>
                    </div>
                    <h1 className="text-2xl font-bold tracking-tight sm:text-3xl">PDF Extraction</h1>
                    <p className="text-sm text-muted-foreground">
                        Measured wall time, OCR volume, memory, and CPU cost across extractor calls.
                    </p>
                </div>

                <div className="flex flex-wrap items-center gap-2">
                    {pdf_extraction?.time_ranges?.map((range) => {
                        const isActive = pdf_extraction.time_range === range.id;
                        return (
                            <Button
                                key={range.id}
                                variant={isActive ? "default" : "outline"}
                                size="sm"
                                aria-pressed={isActive}
                                onClick={() => handleTimeRangeChange(range.id)}
                                className="min-h-[44px] px-4 font-medium"
                            >
                                {range.label}
                            </Button>
                        );
                    })}
                </div>
            </div>

            <div className="flex flex-wrap items-center gap-2">
                <Button
                    variant={currentExtractor === null ? "default" : "outline"}
                    size="sm"
                    aria-pressed={currentExtractor === null}
                    onClick={() => handleExtractorChange(null)}
                    className="min-h-[44px] px-4 font-medium"
                >
                    All
                </Button>
                {EXTRACTOR_OPTIONS.map((extractor) => {
                    const isActive = currentExtractor === extractor;
                    return (
                        <Button
                            key={extractor}
                            variant={isActive ? "default" : "outline"}
                            size="sm"
                            aria-pressed={isActive}
                            onClick={() => handleExtractorChange(extractor)}
                            className="min-h-[44px] px-4 font-medium"
                        >
                            {extractor}
                        </Button>
                    );
                })}
            </div>

            <Card>
                <CardHeader>
                    <CardTitle className="text-lg">Summary by Extractor &amp; Mode</CardTitle>
                    <CardDescription>
                        Counts reflect extractor calls — a retried failure is two calls for one document.
                    </CardDescription>
                </CardHeader>
                <CardContent className="space-y-3">
                    <div className="overflow-x-auto w-full">
                        <Table>
                            <TableHeader>
                                <TableRow>
                                    <TableHead>Extractor</TableHead>
                                    <TableHead>Mode</TableHead>
                                    <TableHead className="text-right">Calls</TableHead>
                                    <TableHead className="text-right">Failed</TableHead>
                                    <TableHead className="text-right">Timed out</TableHead>
                                    <TableHead className="text-right">Truncated</TableHead>
                                    <TableHead className="text-right">Empty text</TableHead>
                                    <TableHead className="text-right">Wall p50</TableHead>
                                    <TableHead className="text-right">Wall p95</TableHead>
                                    <TableHead className="text-right">Wall max</TableHead>
                                    <TableHead className="text-right">Total pages</TableHead>
                                    <TableHead className="text-right">Largest page count</TableHead>
                                    <TableHead className="text-right">Calls &gt; 50 pages</TableHead>
                                    <TableHead className="text-right">OCR pages</TableHead>
                                    <TableHead className="text-right">s / OCR page p50</TableHead>
                                    <TableHead className="text-right">s / OCR page p95</TableHead>
                                    <TableHead className="text-right">s / rendered page p50</TableHead>
                                    <TableHead className="text-right">Peak memory</TableHead>
                                    <TableHead className="text-right">Total CPU</TableHead>
                                </TableRow>
                            </TableHeader>
                            <TableBody>
                                {groups.length === 0 ? (
                                    <TableRow>
                                        <TableCell colSpan={19} className="py-6 text-center text-muted-foreground">
                                            No PDF extraction calls recorded in this time range.
                                        </TableCell>
                                    </TableRow>
                                ) : (
                                    groups.map((group) => (
                                        <TableRow key={`${group.extractor}:${group.mode}`}>
                                            <TableCell className="font-mono text-xs font-semibold">
                                                {group.extractor}
                                            </TableCell>
                                            <TableCell className="font-mono text-xs">{group.mode}</TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.failed_count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.timed_out_count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.truncated_count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.empty_text_count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatMsAsSeconds(group.wall_ms_p50)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatMsAsSeconds(group.wall_ms_p95)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatMsAsSeconds(group.wall_ms_max)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.pages_total)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.page_count_max)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.over_cap_count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(group.ocr_pages_total)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatSeconds(group.seconds_per_ocr_page_p50)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatSeconds(group.seconds_per_ocr_page_p95)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatSeconds(group.seconds_per_render_page_p50)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatKbAsMb(group.peak_rss_kb_max)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatMsAsSeconds(group.cpu_ms_total)}
                                            </TableCell>
                                        </TableRow>
                                    ))
                                )}
                            </TableBody>
                        </Table>
                    </div>
                    <p className="text-xs text-muted-foreground">
                        Truncated applies only to tesseract mode, and a timed-out call usually has no service figures
                        because Rails gave up first.
                    </p>
                </CardContent>
            </Card>

            <Card>
                <CardHeader>
                    <CardTitle className="text-lg">Slowest Calls</CardTitle>
                    <CardDescription>Up to 20 slowest extractor calls in the selected window.</CardDescription>
                </CardHeader>
                <CardContent>
                    <div className="overflow-x-auto w-full">
                        <Table>
                            <TableHeader>
                                <TableRow>
                                    <TableHead>Extractor</TableHead>
                                    <TableHead>PDF path</TableHead>
                                    <TableHead>Mode</TableHead>
                                    <TableHead>Outcome</TableHead>
                                    <TableHead className="text-right">Wall time</TableHead>
                                    <TableHead className="text-right">Pages</TableHead>
                                    <TableHead className="text-right">OCR pages</TableHead>
                                    <TableHead className="text-right">Peak memory</TableHead>
                                    <TableHead>Truncated</TableHead>
                                    <TableHead>Recorded</TableHead>
                                </TableRow>
                            </TableHeader>
                            <TableBody>
                                {slowest.length === 0 ? (
                                    <TableRow>
                                        <TableCell colSpan={10} className="py-6 text-center text-muted-foreground">
                                            No PDF extraction calls recorded in this time range.
                                        </TableCell>
                                    </TableRow>
                                ) : (
                                    slowest.map((row) => (
                                        <TableRow key={row.id}>
                                            <TableCell className="font-mono text-xs font-semibold">
                                                {row.extractor}
                                            </TableCell>
                                            <TableCell className="font-mono text-xs">{row.pdf_path}</TableCell>
                                            <TableCell className="font-mono text-xs">{row.mode ?? DASH}</TableCell>
                                            <TableCell>
                                                <Badge variant="solid" tone={outcomeTone(row.outcome)}>
                                                    {row.outcome}
                                                </Badge>
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatMsAsSeconds(row.wall_ms)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(row.page_count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatCount(row.ocr_page_count)}
                                            </TableCell>
                                            <TableCell className="text-right tabular-nums">
                                                {formatKbAsMb(row.peak_rss_kb)}
                                            </TableCell>
                                            <TableCell>{row.truncated ? "Yes" : "No"}</TableCell>
                                            <TableCell className="text-xs tabular-nums text-muted-foreground">
                                                {row.created_at}
                                            </TableCell>
                                        </TableRow>
                                    ))
                                )}
                            </TableBody>
                        </Table>
                    </div>
                </CardContent>
            </Card>
        </div>
    );
};

export default PdfExtractionIndex;
