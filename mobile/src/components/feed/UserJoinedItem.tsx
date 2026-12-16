import React from "react";
import { Image } from "react-native";
import { Text } from "../ui/Text";

import { PARITY_COPY } from "../../../../app/frontend/sway_constants/parityCopy";
import { useThemeStyles } from "../../theme/useThemeStyles";
import FeedItemShell from "./FeedItemShell";
import type { IFeedItem } from "./types";

interface IProps {
    item: IFeedItem;
}

const UserJoinedItem: React.FC<IProps> = ({ item }) => {
    const { colors: t, fonts } = useThemeStyles();

    return (
        <FeedItemShell
            item={item}
            avatar={
                <Image
                    // oxlint-disable-next-line @typescript-eslint/no-require-imports
                    source={require("../../../assets/sway-logo.png")}
                    accessibilityLabel="Sway"
                    resizeMode="cover"
                    style={{ width: 44, height: 44, borderRadius: 10 }}
                />
            }
            whoLine={
                <>
                    <Text style={{ fontFamily: fonts.emphasis }}>{PARITY_COPY.feed.userJoinedActor}</Text>{" "}
                    {PARITY_COPY.feed.userJoinedAction}
                </>
            }
        >
            <Text
                style={{
                    marginTop: 8,
                    fontFamily: fonts.body,
                    fontSize: 14,
                    lineHeight: 20,
                    color: t.mutedForeground,
                }}
            >
                {PARITY_COPY.feed.userJoinedSummary}
            </Text>
        </FeedItemShell>
    );
};

export default UserJoinedItem;
