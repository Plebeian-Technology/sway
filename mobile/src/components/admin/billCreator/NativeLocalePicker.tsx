import React from "react";
import { requireOptionalNativeModule } from "expo";
import { Platform } from "react-native";
import { PARITY_COPY } from "../../../../../app/frontend/sway_constants/parityCopy";
import { SwayLocalePickerSheet, type SwayLocalePickerSheetProps } from "../../SwayLocalePickerSheet";
import { useThemeStyles } from "../../../theme/useThemeStyles";
import { toFormattedLocaleName } from "../../../utils/locale";

const NativeLocalePicker: React.FC<SwayLocalePickerSheetProps> = (props) => {
    const { colors, colorScheme } = useThemeStyles();

    if ((Platform.OS !== "ios" && Platform.OS !== "android") || !requireOptionalNativeModule("ExpoUI")) {
        return <SwayLocalePickerSheet {...props} />;
    }

    // oxlint-disable-next-line @typescript-eslint/no-require-imports
    const { Host, Picker } = require("@expo/ui") as typeof import("@expo/ui");
    const { locales, currentLocale, onSelect, testID = "locale-picker-trigger", withHoriztonalMargin = true } = props;
    const selectedLocale = locales.find((locale) => locale.id === currentLocale?.id);
    const selectionPrompt = PARITY_COPY.localePicker.title;

    return (
        <Host
            colorScheme={colorScheme}
            seedColor={colors.accent}
            matchContents={{ vertical: true }}
            style={{ minHeight: 44, marginHorizontal: withHoriztonalMargin ? 16 : 0 }}
            testID={testID}
        >
            <Picker
                selectedValue={selectedLocale?.id ?? ""}
                onValueChange={(id) => {
                    if (typeof id === "number") onSelect(id);
                }}
                enabled={locales.length > 0}
                accessibilityLabel={
                    selectedLocale
                        ? `Change locale, currently ${toFormattedLocaleName(selectedLocale.name)}`
                        : selectionPrompt
                }
            >
                {!selectedLocale && <Picker.Item label={selectionPrompt} value="" />}
                {locales.map((locale) => (
                    <Picker.Item key={locale.id} label={toFormattedLocaleName(locale.name)} value={locale.id} />
                ))}
            </Picker>
        </Host>
    );
};

export default NativeLocalePicker;
