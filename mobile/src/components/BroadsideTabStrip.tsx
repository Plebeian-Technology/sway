// @lat: [[mobile-shared-primitives-design#BroadsideTabStrip]]
import React, { useState } from "react";
import { Platform, StyleSheet, View } from "react-native";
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
    const [pressedKey, setPressedKey] = useState<string | null>(null);
    const activeBackground = colorScheme === "dark" ? t.surface2 : t.card;
    const activeColor = prominent ? t.foreground : t.primary;
    const inactiveColor = prominent ? t.foreground : t.mutedForeground;

    return (
        <View
            testID={testID ?? "broadside-tab-strip"}
            accessibilityRole="tablist"
            style={
                prominent
                    ? [styles.billStrip, { borderBottomColor: t.borderStrong }]
                    : {
                          flexDirection: "row",
                          backgroundColor: colorScheme === "dark" ? t.input : t.surface2,
                          borderRadius: radii.tabs,
                          borderCurve: "continuous",
                          borderWidth: 1,
                          borderColor: t.border,
                          padding: 4,
                          gap: 4,
                      }
            }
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
                        onPressIn={prominent ? () => setPressedKey(tab.key) : undefined}
                        onPressOut={prominent ? () => setPressedKey(null) : undefined}
                        style={
                            prominent
                                ? [
                                      styles.billTab,
                                      {
                                          backgroundColor:
                                              pressedKey === tab.key ? t.border : isActive ? t.card : t.surface2,
                                          borderColor: isActive ? t.primary : t.border,
                                          borderBottomColor: isActive ? t.card : t.borderStrong,
                                      },
                                  ]
                                : ({ pressed }) => [
                                      {
                                          flex: 1,
                                          minHeight: 44,
                                          alignItems: "center",
                                          justifyContent: "center",
                                          borderRadius: radii.chip,
                                          borderCurve: "continuous",
                                          paddingHorizontal: 8,
                                          backgroundColor: isActive ? activeBackground : "transparent",
                                          opacity: pressed && !isActive ? 0.7 : 1,
                                      },
                                      isActive && !protocol
                                          ? {
                                                shadowColor: "#000000",
                                                shadowOffset: { width: 0, height: 1 },
                                                shadowOpacity: colorScheme === "dark" ? 0.35 : 0.1,
                                                shadowRadius: 2,
                                                elevation: 1,
                                            }
                                          : null,
                                  ]
                        }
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

const styles = StyleSheet.create({
    billStrip: {
        flexDirection: "row",
        alignSelf: "stretch",
        columnGap: 4,
        borderBottomWidth: 1,
    },
    billTab: {
        flex: 1,
        minWidth: 0,
        minHeight: Platform.OS === "android" ? 48 : 44,
        alignItems: "center",
        justifyContent: "center",
        borderWidth: 1,
        borderTopWidth: 3,
        borderTopLeftRadius: 9,
        borderTopRightRadius: 9,
        paddingHorizontal: 4,
        paddingVertical: 8,
        marginBottom: -1,
    },
});

export default BroadsideTabStrip;
