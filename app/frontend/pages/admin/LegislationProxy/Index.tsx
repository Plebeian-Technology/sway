import { Link, usePoll } from "@inertiajs/react";
import React from "react";
import { Badge } from "app/frontend/components/ui/badge";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "app/frontend/components/ui/card";
import { ROUTES } from "app/frontend/sway_constants";

interface IProps {
    proxy: {
        state: "online" | "disabled" | "unavailable" | "blocked";
        exit_id: string | null;
        ipv4: string | null;
        ipv6: string | null;
        verified_at_4: number | null;
        verified_at_6: number | null;
        established: number | null;
        rejected: number | null;
        started_at: number | null;
        last_established_at: number | null;
        last_rejected_at: number | null;
    };
}

const states = {
    online: ["Exit online", "The exit node is online. Sway checks the outbound address when opening tunnels."],
    blocked: [
        "Exit blocked",
        "The proxy cannot confirm a usable exit node. New tunnels are blocked until the exit passes its checks.",
    ],
    disabled: [
        "Proxy disabled",
        "Sway has no legislation proxy configured. Source requests use the default network route.",
    ],
    unavailable: [
        "Status unavailable",
        "Sway could not read the proxy status. Check that sway-egress is running and reachable.",
    ],
};

const timestamp = (seconds: number | null) => {
    if (seconds === null) return "Never";
    const date = new Date(seconds * 1000);
    if (!Number.isFinite(date.getTime())) return "Unknown";
    return (
        <time dateTime={date.toISOString()}>
            {date.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "long" })}
        </time>
    );
};

const LegislationProxy: React.FC<IProps> = ({ proxy }) => {
    usePoll(30000, { only: ["proxy"] });
    const [label, description] = states[proxy.state];
    const online = proxy.state === "online";
    return (
        <div className="mx-auto w-full max-w-4xl space-y-6 px-4 py-6 sm:px-6">
            <header className="space-y-2">
                <Link
                    href={ROUTES.admin}
                    className="inline-flex min-h-11 items-center text-sm text-muted-foreground hover:underline"
                >
                    Admin
                </Link>
                <div className="flex flex-wrap items-center gap-3">
                    <h1 className="text-2xl font-bold tracking-tight sm:text-3xl">Legislation Proxy</h1>
                    <Badge variant="solid" tone={online ? "success" : "warning"}>
                        {label}
                    </Badge>
                </div>
                <p>{description}</p>
            </header>

            {online && (
                <Card>
                    <CardHeader>
                        <CardTitle>Exit node</CardTitle>
                        <CardDescription className="break-all font-mono">{proxy.exit_id}</CardDescription>
                    </CardHeader>
                    <CardContent>
                        <dl className="grid gap-6 sm:grid-cols-2">
                            {(
                                [
                                    ["IPv4", proxy.ipv4, proxy.verified_at_4],
                                    ["IPv6", proxy.ipv6, proxy.verified_at_6],
                                ] as const
                            ).map(([family, ip, at]) => (
                                <div key={family} className="min-w-0 space-y-1">
                                    <dt className="text-sm font-medium">Last verified outbound {family}</dt>
                                    <dd className="break-all font-mono text-lg">{ip ?? "No observation"}</dd>
                                    {ip && <dd className="text-sm text-muted-foreground">{timestamp(at)}</dd>}
                                </div>
                            ))}
                        </dl>
                    </CardContent>
                </Card>
            )}

            {(online || proxy.state === "blocked") && (
                <Card>
                    <CardHeader>
                        <CardTitle>Tunnel activity</CardTitle>
                        <CardDescription>
                            All clients since the proxy started on {timestamp(proxy.started_at)}. One tunnel can carry
                            multiple requests.
                        </CardDescription>
                    </CardHeader>
                    <CardContent>
                        <dl className="grid gap-6 sm:grid-cols-2">
                            {(
                                [
                                    ["Established", proxy.established, proxy.last_established_at],
                                    ["Rejected", proxy.rejected, proxy.last_rejected_at],
                                ] as const
                            ).map(([name, count, at]) => (
                                <div key={name} className="space-y-1">
                                    <dt className="text-sm font-medium">{name}</dt>
                                    <dd className="text-3xl font-semibold tabular-nums">
                                        {count?.toLocaleString() ?? "—"}
                                    </dd>
                                    <dd className="text-sm text-muted-foreground">Last event · {timestamp(at)}</dd>
                                </div>
                            ))}
                        </dl>
                    </CardContent>
                </Card>
            )}
            <p className="text-sm text-muted-foreground">
                Refreshes every 30 seconds while this page is active. Refreshing does not trigger an IP check.
            </p>
        </div>
    );
};

export default LegislationProxy;
