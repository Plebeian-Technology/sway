import { STAGE_DISPLAY_NAMES } from "app/frontend/components/admin/creator/pipeline-controls/stages";
import type { IPipelineRequestTrafficRow } from "app/frontend/components/admin/creator/pipeline-controls/types";
import {
    Table,
    TableBody,
    TableCaption,
    TableCell,
    TableHead,
    TableHeader,
    TableRow,
} from "app/frontend/components/ui/table";
import { formatDateTime } from "app/frontend/sway_utils/datetimes";

interface IProps {
    rows: IPipelineRequestTrafficRow[];
}

const PROVIDER_LABELS = new Map([
    ["legistar", "Legistar"],
    ["docket_city", "DocketCity"],
]);

const HEALTH_LABELS: Record<IPipelineRequestTrafficRow["health"], string> = {
    healthy: "Healthy",
    paused: "Paused",
    probe_due: "Retry available",
};

// @lat: [[pipeline-progress-panel#Why outbound request traffic follows the displayed run]]
const PipelineRequestTraffic: React.FC<IProps> = ({ rows }) => {
    if (rows.length === 0) return null;

    return (
        <Table>
            <TableCaption className="caption-top mt-0 text-left font-semibold text-foreground">
                Legislative source requests
            </TableCaption>
            <TableHeader>
                <TableRow>
                    <TableHead scope="col">Provider</TableHead>
                    <TableHead scope="col">Stage</TableHead>
                    <TableHead scope="col" className="text-right">
                        Requests
                    </TableHead>
                    <TableHead scope="col" className="text-right">
                        Cache hits
                    </TableHead>
                    <TableHead scope="col" className="text-right">
                        Deferred downloads
                    </TableHead>
                    <TableHead scope="col">Current health</TableHead>
                    <TableHead scope="col">Retry after</TableHead>
                </TableRow>
            </TableHeader>
            <TableBody>
                {rows.map((row) => (
                    <TableRow key={`${row.provider}:${row.stage}`}>
                        <TableCell>{PROVIDER_LABELS.get(row.provider) ?? row.provider}</TableCell>
                        <TableCell>{STAGE_DISPLAY_NAMES[row.stage] ?? row.stage}</TableCell>
                        <TableCell className="text-right tabular-nums">{row.requests}</TableCell>
                        <TableCell className="text-right tabular-nums">{row.cache_hits}</TableCell>
                        <TableCell className="text-right tabular-nums">{row.deferred_downloads}</TableCell>
                        <TableCell>{HEALTH_LABELS[row.health]}</TableCell>
                        <TableCell>
                            {row.retry_at ? <time dateTime={row.retry_at}>{formatDateTime(row.retry_at)}</time> : "—"}
                        </TableCell>
                    </TableRow>
                ))}
            </TableBody>
        </Table>
    );
};

export default PipelineRequestTraffic;
