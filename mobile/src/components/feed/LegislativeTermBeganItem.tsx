import { useThemeStyles } from "../../theme/useThemeStyles";
import React from "react";
import { Text } from "react-native";

import { PARITY_COPY } from "../../../../app/frontend/sway_constants/parityCopy";
import FeedAvatar from "./FeedAvatar";
import FeedItemShell from "./FeedItemShell";
import type { IFeedItem } from "./types";

interface IProps {
    item: IFeedItem;
}

const LegislativeTermBeganItem: React.FC<IProps> = ({ item }) => {
    const { fonts } = useThemeStyles();
    const localeName = item.sway_locale?.name ?? "";

    return (
        <FeedItemShell
            item={item}
            subject="locale"
            avatar={<FeedAvatar kind="locale" localeName={localeName} localeSlug={item.sway_locale?.slug} />}
            whoLine={
                <Text style={{ fontFamily: fonts.emphasis }}>{PARITY_COPY.feed.legislativeTermBegan(localeName)}</Text>
            }
        />
    );
};

export default LegislativeTermBeganItem;
