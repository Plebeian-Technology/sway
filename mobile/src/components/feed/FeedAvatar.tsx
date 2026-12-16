import React, { useState } from "react";
import { Image, View } from "react-native";
import { Text } from "../ui/Text";
import { SvgUri } from "react-native-svg";

import { getInitials, getLocaleAbbreviation } from "../../../../app/frontend/components/feed/avatarText";
import { getApiBaseUrl } from "../../constants/api";
import { useThemeStyles } from "../../theme/useThemeStyles";
import type { IFeedLegislator } from "./types";

const BALTIMORE_FLAG = require("../../../assets/flags/baltimore-maryland-united_states.png");

interface IProps {
    kind: "locale" | "legislator" | "organization";
    localeName?: string;
    localeSlug?: string;
    legislator?: IFeedLegislator;
    organizationName?: string;
}

const FeedAvatar: React.FC<IProps> = ({ kind, localeName = "", localeSlug, legislator, organizationName = "" }) => {
    const { colors: t, fonts, radii } = useThemeStyles();
    const [failedUrl, setFailedUrl] = useState<string | null>(null);

    if (kind === "locale") {
        const abbreviation = (
            <Text
                style={{
                    fontFamily: fonts.emphasis,
                    fontSize: 12,
                    letterSpacing: 0.5,
                    color: t.primary,
                }}
            >
                {getLocaleAbbreviation(localeName)}
            </Text>
        );

        return (
            <View
                style={{
                    width: 44,
                    height: 44,
                    borderRadius: radii.tile,
                    backgroundColor: t.surface3,
                    alignItems: "center",
                    justifyContent: "center",
                    overflow: "hidden",
                    padding: 4,
                }}
            >
                {localeSlug === "baltimore-maryland-united_states" ? (
                    <Image
                        testID="feed-locale-flag"
                        source={BALTIMORE_FLAG}
                        resizeMode="contain"
                        style={{ width: "100%", height: "100%" }}
                    />
                ) : localeSlug ? (
                    <SvgUri
                        testID="feed-locale-flag"
                        uri={`${getApiBaseUrl()}/images/flags/${localeSlug}.svg`}
                        width="100%"
                        height="100%"
                        preserveAspectRatio="xMidYMid meet"
                        fallback={abbreviation}
                    />
                ) : (
                    abbreviation
                )}
            </View>
        );
    }

    if (kind === "organization") {
        return (
            <View
                style={{
                    width: 44,
                    height: 44,
                    borderRadius: radii.tile,
                    backgroundColor: t.surface2,
                    alignItems: "center",
                    justifyContent: "center",
                }}
            >
                <Text style={{ fontFamily: fonts.emphasis, fontSize: 12, color: t.foreground }}>
                    {getInitials(organizationName)}
                </Text>
            </View>
        );
    }

    const fullName = legislator?.full_name ?? "";
    const photoUrl = legislator?.photo_url ?? null;
    const showImage = Boolean(photoUrl) && failedUrl !== photoUrl;

    if (showImage && photoUrl) {
        return (
            <Image
                source={{ uri: photoUrl }}
                accessibilityLabel={fullName}
                onError={() => setFailedUrl(photoUrl)}
                style={{
                    width: 44,
                    height: 44,
                    borderRadius: 22,
                    borderWidth: 1,
                    borderColor: t.border,
                    backgroundColor: t.surface2,
                }}
            />
        );
    }

    return (
        <View
            style={{
                width: 44,
                height: 44,
                borderRadius: 22,
                backgroundColor: t.surface2,
                alignItems: "center",
                justifyContent: "center",
            }}
        >
            <Text style={{ fontFamily: fonts.emphasis, fontSize: 14, color: t.mutedForeground }}>
                {getInitials(fullName)}
            </Text>
        </View>
    );
};

export default FeedAvatar;
