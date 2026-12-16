import React from "react";
import { Platform, Text } from "react-native";
import * as SecureStore from "expo-secure-store";
import { fireEvent, render, screen } from "@testing-library/react-native";
import BillSectionTabs from "../../src/components/BillSectionTabs";
import { ThemeProvider } from "../../src/theme/ThemeProvider";
import { designs } from "../../src/theme/design";

const renderTabs = (mode?: "light" | "dark") =>
    render(
        <ThemeProvider initialMode={mode}>
            <BillSectionTabs
                bill={<Text>Bill content</Text>}
                votes={<Text>Votes content</Text>}
                summaries={<Text>Summaries content</Text>}
            />
        </ThemeProvider>,
    );

describe("BillSectionTabs", () => {
    test("renders the Bill, Votes and Summaries tab labels", () => {
        renderTabs();
        expect(screen.getByRole("tab", { name: "Bill" })).toBeTruthy();
        expect(screen.getByRole("tab", { name: "Votes" })).toBeTruthy();
        expect(screen.getByRole("tab", { name: "Summaries" })).toBeTruthy();
    });

    test.each([
        ["sway", "light"],
        ["sway", "dark"],
        ["protocol", "light"],
        ["protocol", "dark"],
    ] as const)("keeps the selected segment visible on a shared track in %s %s mode", (theme, mode) => {
        jest.mocked(SecureStore.getItem).mockReturnValueOnce(theme);
        renderTabs(mode);
        const colors = designs[theme].palette[mode];
        const touchHeight = Platform.OS === "android" ? 48 : 44;

        expect(screen.getByTestId("broadside-tab-strip")).toHaveStyle({ backgroundColor: colors.surface2, padding: 4 });
        expect(screen.getByRole("tab", { name: "Bill", selected: true })).toHaveStyle({
            minHeight: touchHeight,
            flex: 1,
            backgroundColor: colors.foreground,
        });
        expect(screen.getByText("Bill")).toHaveStyle({ color: colors.background, fontWeight: "700" });
        expect(screen.getByRole("tab", { name: "Summaries", selected: false })).toHaveStyle({
            minHeight: touchHeight,
            flex: 1,
            backgroundColor: "transparent",
        });
        expect(screen.getByText("Summaries")).toHaveStyle({
            color: colors.foreground,
            fontWeight: "500",
        });
        const label = screen.getByText("Summaries");
        expect(label.props.selectable).toBe(true);
        expect(label.props.numberOfLines).toBeUndefined();
        expect(label.props.maxFontSizeMultiplier).toBeUndefined();
    });

    test("shows only the Bill content by default", () => {
        renderTabs();
        expect(screen.getByText("Bill content")).toBeTruthy();
        expect(screen.queryByText("Votes content")).toBeNull();
        expect(screen.queryByText("Summaries content")).toBeNull();
    });

    test("pressing the Votes tab shows only the Votes content and selects that tab", () => {
        renderTabs();
        fireEvent.press(screen.getByText("Votes"));

        expect(screen.getByText("Votes content")).toBeTruthy();
        expect(screen.queryByText("Bill content")).toBeNull();
        expect(screen.queryByText("Summaries content")).toBeNull();
        expect(screen.getByTestId("tab-votes").props.accessibilityState).toEqual(
            expect.objectContaining({ selected: true }),
        );
        expect(screen.getByTestId("tab-bill").props.accessibilityState).toEqual(
            expect.objectContaining({ selected: false }),
        );
    });
});
