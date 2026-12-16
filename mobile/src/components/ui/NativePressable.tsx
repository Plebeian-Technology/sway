import React from "react";
import { Pressable } from "react-native";

// @lat: [[mobile-shared-primitives-design#ui/Text]]
export const reserveLongPressForSelection = () => {};

export function NativePressable({
    onLongPress = reserveLongPressForSelection,
    ...props
}: React.ComponentPropsWithRef<typeof Pressable>) {
    return <Pressable {...props} onLongPress={onLongPress} />;
}
