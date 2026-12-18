import React, { useState } from "react";
import { Alert } from "react-native";
import { useNavigation } from "@react-navigation/native";

import { useOptionalBootstrap } from "../../../hooks/useBootstrap";
import { toFormattedLocaleName } from "../../../utils/locale";
import NativeLocalePicker from "./NativeLocalePicker";

interface IProps {
    billId?: number | null;
    billSwayLocaleId?: number | null;
}

// @lat: [[mobile-bill-creator#Switching Sway locales]]
const BillCreatorSwayLocalePicker: React.FC<IProps> = ({ billId, billSwayLocaleId }) => {
    const navigation = useNavigation();
    const context = useOptionalBootstrap();
    const [pickerKey, setPickerKey] = useState(0);
    const locales = context?.bootstrap?.sway_locales;
    if (!context || !locales?.length) return null;

    const fallback = context.bootstrap?.locale;
    const currentId = billSwayLocaleId ?? context.selectedSwayLocaleId ?? fallback?.id;
    const currentLocale =
        locales.find((item) => item.id === currentId) ?? (fallback?.id === currentId ? fallback : null);

    const onSelect = (id: number) => {
        if (id === currentId) return;
        if (billId == null) {
            void context.refetch(id);
            return;
        }

        const destination = locales.find((item) => item.id === id);
        if (!destination) return;
        Alert.alert(
            `Switch to ${toFormattedLocaleName(destination.name, false)}?`,
            "This bill will stay in its original locale. Leaving it will discard any unsaved changes.",
            [
                { text: "Cancel", style: "cancel", onPress: () => setPickerKey((key) => key + 1) },
                {
                    text: "Switch locale",
                    style: "destructive",
                    onPress: () => {
                        void context.refetch(id);
                        navigation.goBack();
                    },
                },
            ],
        );
    };

    return (
        <NativeLocalePicker
            key={pickerKey}
            locales={locales}
            currentLocale={currentLocale ?? null}
            onSelect={onSelect}
            withHoriztonalMargin={false}
        />
    );
};

export default BillCreatorSwayLocalePicker;
