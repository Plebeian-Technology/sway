import React, { useRef, useState } from "react";
import { ScrollView, View } from "react-native";
import { Text } from "../components/ui/Text";
import { SafeAreaView } from "react-native-safe-area-context";

import { ApiRequestError } from "../api/errors";
import { Pressable } from "../components/ui/Pressable";
import { useCastUserVote, type VoteSupport } from "../hooks/useCastUserVote";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";

export interface PreviewVoteDraft {
    billId: number;
    title: string;
    support: VoteSupport;
}

interface Props {
    vote: PreviewVoteDraft;
    onDone: () => void;
}

// @lat: [[low-friction-voting#Web and mobile preview destinations]]
export default function PreviewVoteScreen({ vote, onDone }: Props) {
    const { submit, isOnline } = useCastUserVote();
    const inFlight = useRef(false);
    const [submitting, setSubmitting] = useState(false);
    const [error, setError] = useState<string | null>(null);
    const [canSubmit, setCanSubmit] = useState(true);
    const label = vote.support === "for" ? PARITY_COPY.votePanel.forLabel : PARITY_COPY.votePanel.againstLabel;

    const submitVote = async () => {
        if (inFlight.current) return;
        inFlight.current = true;
        setSubmitting(true);
        setError(null);
        try {
            await submit(vote.billId, vote.support);
            onDone();
        } catch (e) {
            if (e instanceof ApiRequestError && (e.code === "vote_already_recorded" || e.code === "bill_inactive")) {
                setCanSubmit(false);
                setError(e.message);
            } else {
                setError("Your vote could not be submitted. Try again.");
            }
        } finally {
            inFlight.current = false;
            setSubmitting(false);
        }
    };

    return (
        <SafeAreaView className="flex-1 bg-dominant-light dark:bg-dominant-dark">
            <ScrollView contentContainerStyle={{ flexGrow: 1, justifyContent: "center", padding: 24 }}>
                <View className="gap-4">
                    <Text
                        accessibilityRole="header"
                        className="text-3xl font-heading text-foreground-light dark:text-foreground-dark"
                    >
                        Review your preview vote
                    </Text>
                    <Text className="text-lg font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                        {vote.title}
                    </Text>
                    <Text className="text-base font-open-sans text-foreground-light dark:text-foreground-dark">
                        {label}
                    </Text>
                    {(error || !isOnline) && (
                        <Text
                            accessibilityRole="alert"
                            accessibilityLiveRegion="polite"
                            className="text-sm font-open-sans text-foreground-light dark:text-foreground-dark"
                        >
                            {error ?? PARITY_COPY.vote.offlineMessage}
                        </Text>
                    )}
                    {canSubmit && (
                        <Pressable
                            onPress={() => void submitVote()}
                            disabled={submitting || !isOnline}
                            accessibilityState={{ busy: submitting }}
                        >
                            <Text className="font-open-sans-semibold text-primary-foreground-light dark:text-primary-foreground-dark">
                                {submitting ? "Submitting…" : "Submit vote"}
                            </Text>
                        </Pressable>
                    )}
                    <Pressable onPress={onDone} variant="outline" disabled={submitting}>
                        <Text className="font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                            {canSubmit ? "Skip" : "Continue to Sway"}
                        </Text>
                    </Pressable>
                </View>
            </ScrollView>
        </SafeAreaView>
    );
}
