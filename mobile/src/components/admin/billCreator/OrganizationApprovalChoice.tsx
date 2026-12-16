import React from "react";
import { View } from "react-native";
import { Text } from "../../ui/Text";

import { Pressable } from "../../ui/Pressable";

export interface OrganizationApprovalCandidate {
    id: number;
    name: string;
    sway_locale_id: number | null;
}

interface Props {
    candidateIds: unknown;
    organizations: OrganizationApprovalCandidate[];
    disabled: boolean;
    onChoose: (id: number) => void;
    refresh: () => Promise<void>;
}

const labelText = "text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark";

// @lat: [[organization-position-removal#Renaming an organization changes it everywhere in its locale]]
export default function OrganizationApprovalChoice({
    candidateIds,
    organizations,
    disabled,
    onChoose,
    refresh,
}: Props) {
    if (!Array.isArray(candidateIds) || candidateIds.length === 0) return null;
    const candidates = organizations.filter(({ id }) => candidateIds.includes(id));

    return (
        <View className="gap-2">
            <Text className={labelText}>Choose the organization for this position.</Text>
            <View className="flex-row flex-wrap gap-2">
                {candidates.map(({ id, name, sway_locale_id }) => (
                    <Pressable key={id} variant="outline" disabled={disabled} onPress={() => onChoose(id)}>
                        <Text className={labelText}>
                            {`Approve for ${name} (${sway_locale_id === null ? "Global" : "Local"})`}
                        </Text>
                    </Pressable>
                ))}
                {candidates.length < candidateIds.length && (
                    <Pressable variant="outline" onPress={() => void refresh()}>
                        <Text className={labelText}>Refresh organizations</Text>
                    </Pressable>
                )}
            </View>
        </View>
    );
}
