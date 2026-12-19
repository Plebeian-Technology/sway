import React from "react";
import { View } from "react-native";
import { Text } from "../ui/Text";
import { Check, Minus, Share2, X } from "lucide-react-native";

import { PARITY_COPY } from "../../../../app/frontend/sway_constants/parityCopy";
import { useThemeStyles } from "../../theme/useThemeStyles";
import { Pressable } from "../ui/Pressable";
import type { IFeedBill, TFeedSupport } from "./types";

interface IProps {
    bill: IFeedBill;
    userSupport: TFeedSupport | null;
    onPressBill: (billId: number) => void;
    onShareBill: (bill: IFeedBill) => void;
}

// @lat: [[home-feed#Mobile bill actions]]
const FeedBillActions: React.FC<IProps> = ({ bill, userSupport, onPressBill, onShareBill }) => {
    const { protocol, radii, colors: t, fonts, colorScheme } = useThemeStyles();

    const renderUserVoteStatus = (support: TFeedSupport) => {
        if (support === "FOR") {
            return (
                <View
                    accessible
                    accessibilityRole="text"
                    testID={`feed-user-vote-${bill.id}`}
                    style={{
                        marginRight: "auto",
                        maxWidth: "100%",
                        flexDirection: "row",
                        alignItems: "center",
                        gap: 6,
                        borderRadius: radii.card,
                        borderWidth: 1,
                        borderColor: t.voteFor,
                        backgroundColor: t.successForeground,
                        paddingHorizontal: 12,
                        paddingVertical: 8,
                    }}
                >
                    <Check size={15} color={t.voteFor} strokeWidth={2.5} />
                    <Text style={{ flexShrink: 1, fontFamily: fonts.emphasis, fontSize: 14, color: t.voteFor }}>
                        {PARITY_COPY.feed.voteLabels.youVotedPrefix}
                        {PARITY_COPY.feed.voteLabels.for}
                    </Text>
                </View>
            );
        }
        if (support === "AGAINST") {
            return (
                <View
                    accessible
                    accessibilityRole="text"
                    testID={`feed-user-vote-${bill.id}`}
                    style={{
                        marginRight: "auto",
                        maxWidth: "100%",
                        flexDirection: "row",
                        alignItems: "center",
                        gap: 6,
                        borderRadius: radii.card,
                        borderWidth: 1,
                        borderColor: t.voteAgainst,
                        backgroundColor: protocol
                            ? `${t.voteAgainst}14`
                            : colorScheme === "dark"
                              ? "#2d1619"
                              : "#fdf2f3",
                        paddingHorizontal: 12,
                        paddingVertical: 8,
                    }}
                >
                    <X size={15} color={t.voteAgainst} strokeWidth={2.5} />
                    <Text style={{ flexShrink: 1, fontFamily: fonts.emphasis, fontSize: 14, color: t.voteAgainst }}>
                        {PARITY_COPY.feed.voteLabels.youVotedPrefix}
                        {PARITY_COPY.feed.voteLabels.against}
                    </Text>
                </View>
            );
        }
        return (
            <View
                accessible
                accessibilityRole="text"
                testID={`feed-user-vote-${bill.id}`}
                style={{
                    marginRight: "auto",
                    maxWidth: "100%",
                    flexDirection: "row",
                    alignItems: "center",
                    gap: 6,
                    borderRadius: radii.card,
                    borderWidth: 1,
                    borderColor: t.border,
                    backgroundColor: t.surface2,
                    paddingHorizontal: 12,
                    paddingVertical: 8,
                }}
            >
                <Minus size={15} color={t.mutedForeground} strokeWidth={2.5} />
                <Text style={{ flexShrink: 1, fontFamily: fonts.emphasis, fontSize: 14, color: t.mutedForeground }}>
                    {PARITY_COPY.feed.voteLabels.youAbstained}
                </Text>
            </View>
        );
    };

    const pairedButtons = userSupport === null;

    return (
        <View
            style={{
                marginTop: 14,
                flexDirection: "row",
                flexWrap: "wrap",
                alignItems: pairedButtons ? "stretch" : "center",
                gap: 10,
            }}
        >
            {pairedButtons ? (
                <Pressable
                    size="md"
                    onPress={() => onPressBill(bill.id)}
                    testID={`feed-go-vote-${bill.id}`}
                    accessibilityLabel={PARITY_COPY.feed.voteLabels.goVote}
                    style={{ flex: 1, minWidth: 120, flexDirection: "row", gap: 6 }}
                >
                    <Text
                        maxFontSizeMultiplier={1.3}
                        numberOfLines={1}
                        adjustsFontSizeToFit
                        minimumFontScale={0.75}
                        style={{
                            flexShrink: 1,
                            fontFamily: fonts.emphasis,
                            fontSize: 14,
                            color: t.primaryForeground,
                        }}
                    >
                        {PARITY_COPY.feed.voteLabels.goVote}
                    </Text>
                </Pressable>
            ) : (
                renderUserVoteStatus(userSupport)
            )}
            <Pressable
                variant="outline"
                size="md"
                onPress={() => onShareBill(bill)}
                testID={`feed-share-bill-${bill.id}`}
                accessibilityLabel={PARITY_COPY.bill.shareBill}
                style={pairedButtons ? { flex: 1, minWidth: 120 } : undefined}
            >
                <View
                    testID={`feed-share-bill-content-${bill.id}`}
                    style={{ flexDirection: "row", alignItems: "center", justifyContent: "center", gap: 6 }}
                >
                    <Share2 size={16} color={t.accent} />
                    <Text
                        maxFontSizeMultiplier={1.3}
                        numberOfLines={1}
                        adjustsFontSizeToFit
                        minimumFontScale={0.75}
                        style={{ flexShrink: 1, fontFamily: fonts.emphasis, fontSize: 14, color: t.accent }}
                    >
                        {PARITY_COPY.bill.shareBill}
                    </Text>
                </View>
            </Pressable>
        </View>
    );
};

export default FeedBillActions;
