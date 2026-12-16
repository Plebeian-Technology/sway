// @lat: [[mobile-shared-primitives-design#ui/Pressable]]
import React, { useCallback } from "react";
import { type StyleProp, type ViewStyle } from "react-native";
import { NativePressable as RNPressable } from "./NativePressable";
import * as Haptics from "expo-haptics";
import { useThemeStyles } from "../../theme/useThemeStyles";
import { pressFeedback } from "../../theme/effects";

export type PressableVariant = "default" | "destructive" | "outline" | "ghost";
export type PressableSize = "sm" | "md" | "lg";

export interface PressableProps {
    children: React.ReactNode;
    onPress: () => void;
    variant?: PressableVariant;
    size?: PressableSize;
    disabled?: boolean;
    testID?: string;
    accessibilityLabel?: string;
    accessibilityHint?: string;
    accessibilityRole?: "button" | "checkbox" | "link" | "radio" | "switch";
    accessibilityState?: {
        checked?: boolean;
        expanded?: boolean;
        disabled?: boolean;
        selected?: boolean;
        busy?: boolean;
    };
    className?: string;
    style?: StyleProp<ViewStyle>;
}

// @lat: [[mobile-chrome-and-scroll-layout#Buttons are filled with the brand colour]]
const VARIANT_CLASSES: Record<PressableVariant, string> = {
    default: "bg-accent-light dark:bg-accent-dark border border-accent-light dark:border-accent-dark",
    destructive:
        "bg-destructive-light dark:bg-destructive-dark border border-destructive-light dark:border-destructive-dark",
    outline: "bg-surface-3-light dark:bg-surface-3-dark border-2 border-accent-light dark:border-accent-dark",
    ghost: "bg-transparent",
};

const SIZE_CLASSES: Record<PressableSize, string> = {
    sm: "px-3.5 py-2",
    md: "px-4 py-2",
    lg: "px-5 py-3",
};

const SIZE_MIN_HEIGHT: Record<PressableSize, number> = {
    sm: 44,
    md: 44,
    lg: 52,
};

export function Pressable({
    children,
    onPress,
    variant = "default",
    size = "md",
    disabled = false,
    testID,
    accessibilityLabel,
    accessibilityHint,
    accessibilityRole = "button",
    accessibilityState,
    className,
    style,
}: PressableProps) {
    const { shadow } = useThemeStyles();
    const merged = `rounded-xl ${SIZE_CLASSES[size]} items-center justify-center ${VARIANT_CLASSES[variant]}${className ? ` ${className}` : ""}`;
    const handlePress = useCallback(() => {
        // @lat: [[mobile-shared-primitives-design#ui/Pressable]]
        void Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light).catch(() => undefined);
        onPress();
    }, [onPress]);
    return (
        <RNPressable
            testID={testID}
            accessibilityRole={accessibilityRole}
            accessibilityLabel={accessibilityLabel}
            accessibilityHint={accessibilityHint}
            accessibilityState={{ disabled, ...accessibilityState }}
            disabled={disabled}
            onPress={handlePress}
            className={merged}
            style={({ pressed }) => [
                { minHeight: SIZE_MIN_HEIGHT[size], opacity: disabled ? 0.5 : 1 },
                variant !== "ghost" ? shadow : null,
                pressFeedback(pressed, disabled),
                style,
            ]}
        >
            {children}
        </RNPressable>
    );
}
