// @lat: [[mobile-shared-primitives-design#ui/SegmentedControl]]
import React, { useState } from "react";
import { Platform, StyleSheet, View } from "react-native";
import { NativePressable as Pressable } from "./NativePressable";
import { Text } from "./Text";
import * as Haptics from "expo-haptics";

import { useThemeStyles } from "../../theme/useThemeStyles";
import { readableForeground } from "../StampedBadge";

export interface SegmentedControlProps {
    segments: string[];
    selectedIndex: number;
    onChange: (index: number) => void;
    testID?: string;
    segmentTestIDs?: readonly string[];
    accessibilityLabel?: string;
    variant?: "default" | "joined";
}

export function SegmentedControl({
    segments,
    selectedIndex,
    onChange,
    testID,
    segmentTestIDs,
    accessibilityLabel,
    variant = "default",
}: SegmentedControlProps) {
    const { colors: t } = useThemeStyles();
    const joined = variant === "joined";
    const [pressedIndex, setPressedIndex] = useState<number | null>(null);
    const activeForeground = readableForeground(t.primary);
    const rootTestID = testID ?? "segmented-control";

    return (
        <View
            testID={rootTestID}
            accessibilityRole="tablist"
            accessibilityLabel={accessibilityLabel}
            className={
                joined
                    ? undefined
                    : "flex-row bg-surface-3-light dark:bg-surface-3-dark border border-accent-light dark:border-accent-dark rounded-xl p-1 gap-1"
            }
            style={
                joined ? [styles.joinedGroup, { backgroundColor: t.surface2, borderColor: t.borderStrong }] : undefined
            }
        >
            {segments.map((label, index) => {
                const selected = index === selectedIndex;
                return (
                    <Pressable
                        key={`${index}-${label}`}
                        testID={segmentTestIDs?.[index] ?? `${rootTestID}-segment-${index}`}
                        accessibilityRole="tab"
                        accessibilityState={{ selected }}
                        accessibilityLabel={label}
                        onPress={() => {
                            // @lat: [[mobile-shared-primitives-design#ui/Pressable#Haptic feedback is fire-and-forget]]
                            void Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => undefined);
                            onChange(index);
                        }}
                        onPressIn={joined ? () => setPressedIndex(index) : undefined}
                        onPressOut={joined ? () => setPressedIndex(null) : undefined}
                        className={
                            joined
                                ? undefined
                                : `flex-1 items-center justify-center rounded-lg px-1 ${
                                      selected ? "bg-accent-light dark:bg-accent-dark" : "bg-transparent"
                                  }`
                        }
                        style={
                            joined
                                ? [
                                      styles.joinedSegment,
                                      {
                                          backgroundColor: selected
                                              ? t.primary
                                              : pressedIndex === index
                                                ? t.border
                                                : "transparent",
                                          borderStartWidth: index === 0 ? 0 : StyleSheet.hairlineWidth,
                                          borderStartColor: t.borderStrong,
                                      },
                                  ]
                                : { minHeight: 44 }
                        }
                    >
                        <Text
                            className={
                                joined
                                    ? undefined
                                    : `text-sm font-open-sans-semibold${
                                          selected ? "" : " text-foreground-light dark:text-foreground-dark"
                                      }`
                            }
                            style={
                                joined
                                    ? [styles.joinedLabel, { color: selected ? t.primaryForeground : t.foreground }]
                                    : selected
                                      ? { color: activeForeground }
                                      : undefined
                            }
                            numberOfLines={joined ? undefined : 1}
                        >
                            {label}
                        </Text>
                    </Pressable>
                );
            })}
        </View>
    );
}

const styles = StyleSheet.create({
    joinedGroup: {
        flexDirection: "row",
        alignSelf: "stretch",
        borderWidth: 1,
        borderRadius: 12,
        borderCurve: "continuous",
        overflow: "hidden",
    },
    joinedSegment: {
        flex: 1,
        minWidth: 0,
        minHeight: Platform.OS === "android" ? 48 : 44,
        alignItems: "center",
        justifyContent: "center",
        paddingHorizontal: 4,
        paddingVertical: 8,
    },
    joinedLabel: {
        fontSize: 15,
        fontWeight: "600",
        textAlign: "center",
    },
});

export default SegmentedControl;
