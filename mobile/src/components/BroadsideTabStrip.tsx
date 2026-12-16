// @lat: [[mobile-shared-primitives-design#BroadsideTabStrip]]
import React from "react";
import { Platform, View } from "react-native";
import * as Haptics from "expo-haptics";

import { useThemeStyles } from "../theme/useThemeStyles";
import { NativePressable as Pressable } from "./ui/NativePressable";
import { Text } from "./ui/Text";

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
    const trackBackground = prominent || colorScheme === "light" ? t.surface2 : t.input;
    const activeBackground = prominent ? t.foreground : colorScheme === "dark" ? t.surface2 : t.card;
    const activeColor = prominent ? t.background : t.primary;
    const inactiveColor = prominent ? t.foreground : t.mutedForeground;

    return (
        <View
            testID={testID ?? "broadside-tab-strip"}
            accessibilityRole="tablist"
            style={{
                flexDirection: "row",
                backgroundColor: trackBackground,
                borderRadius: prominent ? 14 : radii.tabs,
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
                                minHeight: prominent && Platform.OS === "android" ? 48 : 44,
                                alignItems: "center",
                                justifyContent: "center",
                                borderRadius: prominent ? 10 : radii.chip,
                                borderCurve: "continuous",
                                paddingHorizontal: prominent ? 4 : 8,
                                backgroundColor: isActive
                                    ? activeBackground
                                    : prominent && pressed
                                      ? t.border
                                      : "transparent",
                                opacity: pressed && !prominent && !isActive ? 0.7 : 1,
                            },
                            prominent ? { minWidth: 0, paddingVertical: 8 } : null,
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
                            maxFontSizeMultiplier={prominent ? undefined : 1.3}
                            numberOfLines={prominent ? undefined : 1}
                            adjustsFontSizeToFit={!prominent}
                            minimumFontScale={prominent ? undefined : 0.75}
                            style={{
                                fontFamily: prominent ? undefined : isActive ? fonts.emphasis : fonts.regular,
                                fontWeight: prominent ? (isActive ? "700" : "500") : undefined,
                                fontSize: prominent ? 15 : 14,
                                textAlign: prominent ? "center" : undefined,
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
