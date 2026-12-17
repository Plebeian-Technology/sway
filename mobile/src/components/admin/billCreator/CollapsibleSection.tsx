// @lat: [[mobile-bill-creator#Sections#The pipeline read-only panels]]
import React, { useState } from "react";
import { View } from "react-native";
import { ChevronDown, ChevronRight } from "lucide-react-native";
import { useThemeStyles } from "../../../theme/useThemeStyles";
import { Text } from "../../ui/Text";
import { NativePressable } from "../../ui/NativePressable";

interface CollapsibleSectionProps {
    testID: string;
    title: string;
    children: React.ReactNode;
    initiallyOpen?: boolean;
    inline?: boolean;
}

const CollapsibleSection: React.FC<CollapsibleSectionProps> = ({
    testID,
    title,
    children,
    initiallyOpen = false,
    inline = false,
}) => {
    const [open, setOpen] = useState(initiallyOpen);
    const { colors } = useThemeStyles();
    const Chevron = open ? ChevronDown : ChevronRight;
    return (
        <View
            testID={testID}
            className={inline ? "border-t border-border-light" : "mx-4 mt-4 rounded-[12px] bg-card-light"}
        >
            <NativePressable
                testID={`${testID}-toggle`}
                accessibilityRole="button"
                accessibilityState={{ expanded: open }}
                onPress={() => setOpen(!open)}
                className={`flex-row gap-3 items-center min-h-[52px] py-3 active:opacity-60 ${inline ? "" : "px-4"}`}
            >
                <Text className="flex-1 text-base font-open-sans-semibold text-foreground-light">{title}</Text>
                <Chevron size={20} color={colors.mutedForeground} />
            </NativePressable>
            {open ? (
                <View className={inline ? "gap-2" : "mx-4 border-t border-border-light py-3 gap-2"}>{children}</View>
            ) : null}
        </View>
    );
};

export default CollapsibleSection;
