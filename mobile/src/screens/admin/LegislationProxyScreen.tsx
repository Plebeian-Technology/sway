// @lat: [[mobile-admin-area#The legislation proxy screen]]
import React from "react";
import { ActivityIndicator, RefreshControl, ScrollView, View } from "react-native";
import { Text } from "../../components/ui/Text";

import { EmptyState } from "../../components/ui/EmptyState";
import { ListRow } from "../../components/ui/ListRow";
import { useLegislationProxy } from "../../hooks/admin/useLegislationProxy";

const STATUS = {
    online: ["Exit online", "Sway checks the outbound address when opening tunnels."],
    blocked: ["Exit blocked", "New tunnels are blocked until the exit node passes its checks."],
    disabled: ["Proxy disabled", "Legislation requests use the default network route."],
    unavailable: ["Status unavailable", "Sway could not read the proxy status."],
} as const;

const timestamp = (seconds: number | null) => {
    if (seconds === null) return "Never";
    const date = new Date(seconds * 1000);
    return Number.isFinite(date.getTime()) ? date.toLocaleString() : "Unknown";
};

const Heading = ({ children }: { children: string }) => (
    <Text
        accessibilityRole="header"
        className="px-4 pt-5 pb-2 text-lg font-heading text-foreground-light dark:text-foreground-dark"
    >
        {children}
    </Text>
);

const LegislationProxyScreen: React.FC = () => {
    const { proxy, refreshing, error, refresh } = useLegislationProxy();

    return (
        <ScrollView
            testID="admin-legislation-proxy-screen"
            className="flex-1 bg-dominant-light dark:bg-dominant-dark"
            contentContainerStyle={{ paddingBottom: 24 }}
            refreshControl={
                <RefreshControl
                    refreshing={refreshing}
                    onRefresh={() => void refresh(true)}
                    accessibilityLabel="Pull to refresh proxy status"
                />
            }
        >
            <Heading>Legislation Proxy</Heading>
            {error ? (
                <EmptyState title={error} />
            ) : proxy === null ? (
                <ActivityIndicator className="py-12" accessibilityLabel="Loading proxy status" />
            ) : (
                <>
                    <ListRow label={STATUS[proxy.state][0]} description={STATUS[proxy.state][1]} />
                    {proxy.state === "online" && (
                        <View>
                            <Heading>Exit node</Heading>
                            <ListRow label="Exit ID" description={proxy.exit_id ?? "Unknown"} />
                            <ListRow
                                label="Last verified outbound IPv4"
                                description={
                                    proxy.ipv4 ? `${proxy.ipv4} · ${timestamp(proxy.verified_at_4)}` : "No observation"
                                }
                            />
                            <ListRow
                                label="Last verified outbound IPv6"
                                description={
                                    proxy.ipv6 ? `${proxy.ipv6} · ${timestamp(proxy.verified_at_6)}` : "No observation"
                                }
                            />
                        </View>
                    )}
                    {(proxy.state === "online" || proxy.state === "blocked") && (
                        <View>
                            <Heading>Tunnel activity</Heading>
                            {proxy.started_at !== null && (
                                <ListRow label="Proxy started" description={timestamp(proxy.started_at)} />
                            )}
                            <ListRow
                                label={`Established · ${proxy.established?.toLocaleString() ?? "—"}`}
                                description={`Last event · ${timestamp(proxy.last_established_at)}`}
                            />
                            <ListRow
                                label={`Rejected · ${proxy.rejected?.toLocaleString() ?? "—"}`}
                                description={`Last event · ${timestamp(proxy.last_rejected_at)}`}
                            />
                        </View>
                    )}
                </>
            )}
        </ScrollView>
    );
};

export default LegislationProxyScreen;
