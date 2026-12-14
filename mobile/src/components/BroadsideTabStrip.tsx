// @lat: [[mobile-shared-primitives-design#BroadsideTabStrip]]
import React from "react";
import { Pressable, Text, View } from "react-native";
import * as Haptics from "expo-haptics";

import { useThemeStyles } from "../theme/useThemeStyles";

export interface TabItem {
    key: string;
    label: string;
}

export interface BroadsideTabStripProps {
    tabs: TabItem[];
    activeKey: string;
    onChange: (key: string) => void;
    variant?: "default" | "prominent";
    testID?: string;
}

const tapHaptic = (): void => {
    try {
        if (typeof Haptics.impactAsync === "function" && Haptics.ImpactFeedbackStyle?.Light) {
            void Promise.resolve(Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light)).catch(() => undefined);
        }
    } catch {}
};

export function BroadsideTabStrip({ tabs, activeKey, onChange, variant = "default", testID }: BroadsideTabStripProps) {
    const { protocol, radii, colors: t, fonts, colorScheme } = useThemeStyles();
    const prominent = variant === "prominent";
    const activeBackground = prominent ? t.primary : colorScheme === "dark" ? t.surface2 : t.card;
    const inactiveBackground = prominent ? t.card : "transparent";
    const activeColor = prominent ? t.primaryForeground : t.primary;
    const inactiveColor = prominent ? t.cardForeground : t.mutedForeground;

    return (
        <View
            testID={testID ?? "broadside-tab-strip"}
            accessibilityRole="tablist"
            style={{
                flexDirection: "row",
                backgroundColor: prominent ? "transparent" : colorScheme === "dark" ? t.input : t.surface2,
                borderRadius: radii.tabs,
                borderCurve: "continuous",
                borderWidth: prominent ? 0 : 1,
                borderColor: t.border,
                padding: prominent ? 0 : 4,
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
                                minHeight: prominent ? 56 : 44,
                                alignItems: "center",
                                justifyContent: "center",
                                borderRadius: radii.chip,
                                borderCurve: "continuous",
                                paddingHorizontal: prominent ? 2 : 8,
                                borderWidth: prominent ? 1 : 0,
                                borderColor: isActive ? t.primary : t.borderStrong,
                                backgroundColor: isActive ? activeBackground : inactiveBackground,
                                opacity: pressed && (prominent || !isActive) ? 0.7 : 1,
                            },
                            isActive && !prominent && !protocol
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
                                fontFamily: isActive || prominent ? fonts.emphasis : fonts.regular,
                                fontSize: prominent ? 16 : 14,
                                color: isActive ? activeColor : inactiveColor,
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
