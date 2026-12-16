import React from "react";
import { Text as NativeText } from "react-native";
import { reserveLongPressForSelection } from "./NativePressable";

// @lat: [[mobile-shared-primitives-design#ui/Text]]
export function Text({ selectable = true, onLongPress, ...props }: React.ComponentPropsWithRef<typeof NativeText>) {
    return (
        <NativeText
            {...props}
            selectable={selectable}
            onLongPress={onLongPress ?? (props.onPress ? reserveLongPressForSelection : undefined)}
        />
    );
}
