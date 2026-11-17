import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

const routerGetMock = vi.fn<(...args: unknown[]) => void>();

vi.mock("@inertiajs/react", () => ({
    Link: ({ children, href }: { children: React.ReactNode; href: string }) => <a href={href}>{children}</a>,
    router: {
        get: (...args: unknown[]) => routerGetMock(...args),
    },
}));

import PdfExtractionIndex, { type IPdfExtractionMetrics } from "app/frontend/pages/admin/PdfExtraction/Index";

const sampleMetrics: IPdfExtractionMetrics = {
    time_range: "30d",
    time_ranges: [
        { id: "24h", label: "Last 24 Hours" },
        { id: "7d", label: "Last 7 Days" },
        { id: "30d", label: "Last 30 Days" },
        { id: "all", label: "All Time" },
    ],
    extractor: null,
    groups: [
        {
            extractor: "TestimonyOcrProbe",
            mode: "mutool_ocr",
            count: 14,
            failed_count: 1,
            timed_out_count: 0,
            truncated_count: 0,
            empty_text_count: 0,
            wall_ms_p50: 2500,
            wall_ms_p95: 8400,
            wall_ms_max: 12300,
            pages_total: 42,
            ocr_pages_total: 38,
            page_count_max: 12,
            over_cap_count: 0,
            seconds_per_ocr_page_p50: 1.25,
            seconds_per_ocr_page_p95: 2.8,
            seconds_per_render_page_p50: null,
            peak_rss_kb_max: 65536,
            cpu_ms_total: 18500,
        },
    ],
    slowest: [
        {
            id: 99,
            extractor: "TestimonyOcrProbe",
            pdf_path: "testimony/24-0001/hearing.pdf",
            mode: "mutool_ocr",
            outcome: "succeeded",
            wall_ms: 12300,
            page_count: 12,
            ocr_page_count: 12,
            peak_rss_kb: 65536,
            truncated: false,
            created_at: "2026-11-16T12:00:00Z",
        },
    ],
};

describe("PdfExtractionIndex", () => {
    afterEach(() => {
        cleanup();
        vi.clearAllMocks();
    });

    it("renders a group row and a slowest row from props", () => {
        render(<PdfExtractionIndex pdf_extraction={sampleMetrics} />);

        expect(screen.getByRole("heading", { level: 1, name: "PDF Extraction" })).toBeInTheDocument();
        expect(screen.getByRole("columnheader", { name: "Calls" })).toBeInTheDocument();
        expect(screen.getAllByText("TestimonyOcrProbe").length).toBeGreaterThanOrEqual(2);
        expect(screen.getAllByText("mutool_ocr").length).toBeGreaterThanOrEqual(2);
        expect(screen.getByText("14")).toBeInTheDocument();
        expect(screen.getByText("2.50s")).toBeInTheDocument();
        expect(screen.getByText("8.40s")).toBeInTheDocument();
        expect(screen.getAllByText("12.30s").length).toBeGreaterThanOrEqual(2);
        expect(screen.getAllByText("64.0 MB").length).toBeGreaterThanOrEqual(2);
        expect(screen.getByText("18.50s")).toBeInTheDocument();
        expect(screen.getByText("testimony/24-0001/hearing.pdf")).toBeInTheDocument();
        expect(screen.getByText(/truncated applies only to tesseract mode/i)).toBeInTheDocument();
        expect(screen.getByText(/timed-out call usually has no service figures/i)).toBeInTheDocument();
    });

    it("renders a dash for nil values", () => {
        const metricsWithNils: IPdfExtractionMetrics = {
            ...sampleMetrics,
            groups: [
                {
                    extractor: "MupdfExtractor",
                    mode: "unknown",
                    count: 1,
                    failed_count: 0,
                    timed_out_count: 1,
                    truncated_count: 0,
                    empty_text_count: 0,
                    wall_ms_p50: 300000,
                    wall_ms_p95: 300000,
                    wall_ms_max: 300000,
                    pages_total: 0,
                    ocr_pages_total: 0,
                    page_count_max: null,
                    over_cap_count: 0,
                    seconds_per_ocr_page_p50: null,
                    seconds_per_ocr_page_p95: null,
                    seconds_per_render_page_p50: null,
                    peak_rss_kb_max: null,
                    cpu_ms_total: null,
                },
            ],
            slowest: [
                {
                    id: 100,
                    extractor: "MupdfExtractor",
                    pdf_path: "bills/raw/baltimore/24-0002/bill.pdf",
                    mode: null,
                    outcome: "timed_out",
                    wall_ms: 300000,
                    page_count: null,
                    ocr_page_count: null,
                    peak_rss_kb: null,
                    truncated: false,
                    created_at: "2026-11-16T13:00:00Z",
                },
            ],
        };

        render(<PdfExtractionIndex pdf_extraction={metricsWithNils} />);

        expect(screen.getAllByText("—").length).toBeGreaterThanOrEqual(10);
    });

    it("renders the empty state when there are no rows", () => {
        render(
            <PdfExtractionIndex
                pdf_extraction={{
                    ...sampleMetrics,
                    groups: [],
                    slowest: [],
                }}
            />,
        );

        expect(screen.getAllByText(/No PDF extraction calls recorded/i)).toHaveLength(2);
    });

    it("handles time range and extractor changes via router.get", () => {
        render(<PdfExtractionIndex pdf_extraction={sampleMetrics} />);

        fireEvent.click(screen.getByRole("button", { name: "Last 7 Days" }));
        expect(routerGetMock).toHaveBeenCalledWith(
            "/admin/pdf_extraction",
            { time_range: "7d", extractor: undefined },
            expect.objectContaining({ preserveScroll: true }),
        );

        fireEvent.click(screen.getByRole("button", { name: "TestimonyOcrProbe" }));
        expect(routerGetMock).toHaveBeenCalledWith(
            "/admin/pdf_extraction",
            { time_range: "30d", extractor: "TestimonyOcrProbe" },
            expect.objectContaining({ preserveScroll: true }),
        );
    });

    it("clears extractor filter when All is clicked", () => {
        render(<PdfExtractionIndex pdf_extraction={{ ...sampleMetrics, extractor: "TestimonyOcrProbe" }} />);

        expect(screen.getByRole("button", { name: "TestimonyOcrProbe" })).toHaveAttribute("aria-pressed", "true");
        fireEvent.click(screen.getByRole("button", { name: "All" }));

        expect(routerGetMock).toHaveBeenCalledWith(
            "/admin/pdf_extraction",
            { time_range: "30d", extractor: undefined },
            expect.objectContaining({ preserveScroll: true }),
        );
    });
});
