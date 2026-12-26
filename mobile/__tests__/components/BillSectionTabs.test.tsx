import React, { useState } from "react";
import { Platform, StyleSheet, Text } from "react-native";
import * as SecureStore from "expo-secure-store";
import { fireEvent, render, screen, setupAllComponents } from "react-native-css-interop/test";
import BillSectionTabs from "../../src/components/BillSectionTabs";
import { ThemeProvider } from "../../src/theme/ThemeProvider";
import { designs } from "../../src/theme/design";

const Tabs = () => {
    const [selectedIndex, setSelectedIndex] = useState(0);
    return (
        <BillSectionTabs
            bill={<Text>Bill content</Text>}
            votes={<Text>Votes content</Text>}
            summaries={<Text>Voices content</Text>}
            selectedIndex={selectedIndex}
            onChange={setSelectedIndex}
        />
    );
};

const renderTabs = (mode?: "light" | "dark") =>
    render(
        <ThemeProvider initialMode={mode}>
            <Tabs />
        </ThemeProvider>,
    );

describe("BillSectionTabs", () => {
    beforeAll(setupAllComponents);

    test("renders the Bill, Votes and Voices tab labels", () => {
        renderTabs();
        expect(screen.getByRole("tab", { name: "Bill" })).toBeTruthy();
        expect(screen.getByRole("tab", { name: "Votes" })).toBeTruthy();
        expect(screen.getByRole("tab", { name: "Voices" })).toBeTruthy();
    });

    test.each([
        ["sway", "light"],
        ["sway", "dark"],
        ["protocol", "light"],
        ["protocol", "dark"],
    ] as const)("keeps the joined button layout and selection through NativeWind in %s %s mode", (theme, mode) => {
        jest.mocked(SecureStore.getItem).mockReturnValueOnce(theme);
        renderTabs(mode);
        const colors = designs[theme].palette[mode];
        const touchHeight = Platform.OS === "android" ? 48 : 44;

        expect(screen.getByTestId("broadside-tab-strip")).toHaveStyle({
            alignSelf: "stretch",
            borderWidth: 1,
            borderColor: colors.borderStrong,
            backgroundColor: colors.surface2,
        });
        expect(screen.getByTestId("broadside-tab-strip").props.accessibilityLabel).toBe("Bill sections");
        expect(screen.getByRole("tab", { name: "Bill", selected: true })).toHaveStyle({
            minHeight: touchHeight,
            flex: 1,
            backgroundColor: colors.primary,
            borderStartWidth: 0,
        });
        expect(screen.getByText("Bill")).toHaveStyle({ color: colors.primaryForeground, fontWeight: "600" });
        expect(screen.getByRole("tab", { name: "Voices", selected: false })).toHaveStyle({
            minHeight: touchHeight,
            flex: 1,
            backgroundColor: "transparent",
            borderStartWidth: StyleSheet.hairlineWidth,
            borderStartColor: colors.borderStrong,
        });
        expect(screen.getByText("Voices")).toHaveStyle({
            color: colors.foreground,
            fontSize: 15,
            fontWeight: "600",
        });
        const label = screen.getByText("Voices");
        expect(label.props.selectable).toBe(true);
        expect(label.props.numberOfLines).toBeUndefined();
        expect(label.props.maxFontSizeMultiplier).toBeUndefined();
    });

    test("shows only the Bill content by default", () => {
        renderTabs();
        expect(screen.getByText("Bill content")).toBeTruthy();
        expect(screen.queryByText("Votes content")).toBeNull();
        expect(screen.queryByText("Voices content")).toBeNull();
    });

    test("pressing the Votes tab shows only the Votes content and selects that tab", () => {
        renderTabs();
        fireEvent.press(screen.getByText("Votes"));

        expect(screen.getByText("Votes content")).toBeTruthy();
        expect(screen.queryByText("Bill content")).toBeNull();
        expect(screen.queryByText("Voices content")).toBeNull();
        expect(screen.getByTestId("tab-votes").props.accessibilityState).toEqual(
            expect.objectContaining({ selected: true }),
        );
        expect(screen.getByTestId("tab-bill").props.accessibilityState).toEqual(
            expect.objectContaining({ selected: false }),
        );
    });
});
