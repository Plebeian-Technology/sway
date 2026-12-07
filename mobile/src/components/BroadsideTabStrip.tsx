// @lat: [[mobile-shared-primitives-design#BroadsideTabStrip]]
import React from "react";
import { Pressable, Text, View } from "react-native";
import * as Haptics from "expo-haptics";

import { useTheme } from "../theme/ThemeProvider";
import { swayTokens } from "../theme/tokens";

export interface TabItem {
    key: string;
    label: string;
}

export interface BroadsideTabStripProps {
    tabs: TabItem[];
    activeKey: string;
    onChange: (key: string) => void;
    testID?: string;
}

const tapHaptic = (): void => {
    try {
        if (typeof Haptics.impactAsync === "function" && Haptics.ImpactFeedbackStyle?.Light) {
            void Promise.resolve(Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light)).catch(() => undefined);
        }
    } catch {}
};

export function BroadsideTabStrip({ tabs, activeKey, onChange, testID }: BroadsideTabStripProps) {
    const { colorScheme } = useTheme();
    const t = swayTokens[colorScheme];

    return (
        <View
            testID={testID ?? "broadside-tab-strip"}
            accessibilityRole="tablist"
            style={{
                flexDirection: "row",
                backgroundColor: colorScheme === "dark" ? t.input : t.surface2,
                borderRadius: 10,
                borderCurve: "continuous",
                borderWidth: 1,
                borderColor: t.border,
                padding: 4,
                gap: 4,
            }}
        >
            {tabs.map((tab) => {
                const isActive = tab.key === activeKey;
                return (
                    <Pressable
                        key={tab.key}
                        testID={`tab-${tab.key}`}
                        onPress={() => {
                            if (!isActive) tapHaptic();
                            onChange(tab.key);
                        }}
                        accessibilityRole="tab"
                        accessibilityState={{ selected: isActive }}
                        accessibilityLabel={tab.label}
                        style={({ pressed }) => [
                            {
                                flex: 1,
                                minHeight: 44,
                                alignItems: "center",
                                justifyContent: "center",
                                borderRadius: 7,
                                borderCurve: "continuous",
                                paddingHorizontal: 8,
                                backgroundColor: isActive
                                    ? colorScheme === "dark"
                                        ? t.surface2
                                        : t.card
                                    : "transparent",
                                opacity: !isActive && pressed ? 0.7 : 1,
                            },
                            isActive
                                ? {
                                      shadowColor: "#000000",
                                      shadowOffset: { width: 0, height: 1 },
                                      shadowOpacity: colorScheme === "dark" ? 0.35 : 0.1,
                                      shadowRadius: 2,
                                      elevation: 1,
                                  }
                                : null,
                        ]}
                    >
                        {/* @lat: [[mobile-shared-primitives-design#BroadsideTabStrip#No animation]] */}
                        <Text
                            maxFontSizeMultiplier={1.3}
                            numberOfLines={1}
                            adjustsFontSizeToFit
                            minimumFontScale={0.75}
                            style={{
                                fontFamily: isActive ? "OpenSans-SemiBold" : "OpenSans-Regular",
                                fontSize: 14,
                                color: isActive ? t.primary : t.mutedForeground,
                            }}
                        >
                            {tab.label}
                        </Text>
                    </Pressable>
                );
            })}
        </View>
    );
}

export default BroadsideTabStrip;
