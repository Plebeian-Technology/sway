import React from "react";
import { act, fireEvent, render, screen } from "@testing-library/react-native";
import type { PickerItemProps, PickerProps, UniversalHostProps } from "@expo/ui";
import { requireOptionalNativeModule } from "expo";
import { ActionSheetIOS, Alert, Platform } from "react-native";
import BillCreatorSwayLocalePicker from "../../../../src/components/admin/billCreator/BillCreatorSwayLocalePicker";
import NativeLocalePicker from "../../../../src/components/admin/billCreator/NativeLocalePicker";
import { ThemeProvider } from "../../../../src/theme/ThemeProvider";
import type { Locale } from "../../../../src/utils/locale";

jest.mock("expo", () => ({
    ...jest.requireActual<typeof import("expo")>("expo"),
    requireOptionalNativeModule: jest.fn(),
}));

jest.mock("@expo/ui", () => {
    const { Text, View } = jest.requireActual<typeof import("react-native")>("react-native");
    const { useState } = jest.requireActual<typeof import("react")>("react");
    const Picker = (props: PickerProps) => {
        const [selectedValue, setSelectedValue] = useState(props.selectedValue);
        const onValueChange = (value: string | number) => {
            setSelectedValue(value);
            props.onValueChange(value);
        };
        return <View {...{ ...props, selectedValue, onValueChange }} />;
    };

    return {
        Host: (props: UniversalHostProps) => <View {...props} />,
        Picker: Object.assign(Picker, {
            Item: ({ label }: PickerItemProps) => <Text>{label}</Text>,
        }),
    };
});

const mockGoBack = jest.fn();
const mockRefetch = jest.fn();
jest.mock("@react-navigation/native", () => ({ useNavigation: () => ({ goBack: mockGoBack }) }));
jest.mock("../../../../src/hooks/useBootstrap", () => ({
    useOptionalBootstrap: () => ({ bootstrap: { sway_locales: mockLocales }, refetch: mockRefetch }),
}));

const locale = (id: number, name: string): Locale => ({
    id,
    name,
    city: "",
    region_code: "",
    region_name: "",
    country: "",
    icon_url: "",
    time_zone: "",
    current_session_start_date: "",
});

const mockLocales = [locale(1, "baltimore-maryland-united_states"), locale(2, "congress-congress-united_states")];
const originalOS = Platform.OS;

afterEach(() => {
    Platform.OS = originalOS;
    jest.restoreAllMocks();
    jest.mocked(requireOptionalNativeModule).mockReset();
});

test.each(["ios", "android"] as const)("selects a locale by ID through the native picker on %s", (os) => {
    Platform.OS = os;
    jest.mocked(requireOptionalNativeModule).mockReturnValue({});
    const onSelect = jest.fn();

    render(
        <ThemeProvider initialMode="dark">
            <NativeLocalePicker
                locales={mockLocales}
                currentLocale={mockLocales[0]}
                onSelect={onSelect}
                testID="admin-locale"
            />
        </ThemeProvider>,
    );

    expect(requireOptionalNativeModule).toHaveBeenCalledWith("ExpoUI");
    expect(screen.getByTestId("admin-locale").props.colorScheme).toBe("dark");
    expect(screen.getByText("U.S. Congress")).toBeOnTheScreen();
    const picker = screen.getByLabelText("Change locale, currently Baltimore, Maryland, United States");
    expect(picker.props.selectedValue).toBe(1);
    fireEvent(picker, "valueChange", 2);
    expect(onSelect).toHaveBeenCalledWith(2);
});

test("cancelling a saved bill switch resets the native selection without leaving the bill", () => {
    Platform.OS = "ios";
    jest.mocked(requireOptionalNativeModule).mockReturnValue({});
    const alert = jest.spyOn(Alert, "alert").mockImplementation(() => {});
    render(<BillCreatorSwayLocalePicker billId={42} billSwayLocaleId={1} />);

    const picker = () => screen.getByLabelText("Change locale, currently Baltimore, Maryland, United States");
    fireEvent(picker(), "valueChange", 2);
    expect(picker().props.selectedValue).toBe(2);
    act(() => alert.mock.calls[0][2]?.[0].onPress?.());
    expect(picker().props.selectedValue).toBe(1);
    expect(mockGoBack).not.toHaveBeenCalled();
    expect(mockRefetch).not.toHaveBeenCalled();
});

test("shows a prompt until a locale is selected", () => {
    Platform.OS = "ios";
    jest.mocked(requireOptionalNativeModule).mockReturnValue({});
    const onSelect = jest.fn();

    render(<NativeLocalePicker locales={mockLocales} currentLocale={null} onSelect={onSelect} />);

    const picker = screen.getByLabelText("Select Locale");
    expect(picker.props.selectedValue).toBe("");
    expect(screen.getByText("Select Locale")).toBeOnTheScreen();
    fireEvent(picker, "valueChange", "");
    expect(onSelect).not.toHaveBeenCalled();
    fireEvent(picker, "valueChange", 1);
    expect(onSelect).toHaveBeenCalledWith(1);
});

test("uses the existing locale sheet when the app has no Expo UI native module", () => {
    Platform.OS = "ios";
    jest.mocked(requireOptionalNativeModule).mockReturnValue(null);
    const showSheet = jest.spyOn(ActionSheetIOS, "showActionSheetWithOptions").mockImplementation(() => {});
    const onSelect = jest.fn();

    render(<NativeLocalePicker locales={mockLocales} currentLocale={null} onSelect={onSelect} testID="admin-locale" />);

    fireEvent.press(screen.getByTestId("admin-locale"));
    const [options, select] = showSheet.mock.calls[0];
    expect(options.options).toEqual(["Cancel", "Baltimore, Maryland, United States", "U.S. Congress"]);
    select(2);
    expect(onSelect).toHaveBeenCalledWith(2);
});
