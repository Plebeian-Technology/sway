import React from "react";
import { Text } from "react-native";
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
    ] as const)("makes the tabs distinct controls in %s %s mode", (theme, mode) => {
        jest.mocked(SecureStore.getItem).mockReturnValueOnce(theme);
        renderTabs(mode);
        const { palette, fonts } = designs[theme];
        const colors = palette[mode];

        expect(screen.getByTestId("broadside-tab-strip")).toHaveStyle({ padding: 0, borderWidth: 0 });
        expect(screen.getByRole("tab", { name: "Bill", selected: true })).toHaveStyle({
            minHeight: 56,
            backgroundColor: colors.primary,
        });
        expect(screen.getByText("Bill")).toHaveStyle({ color: colors.primaryForeground, fontSize: 16 });
        expect(screen.getByRole("tab", { name: "Summaries", selected: false })).toHaveStyle({
            minHeight: 56,
            backgroundColor: colors.card,
            borderWidth: 1,
            borderColor: colors.borderStrong,
        });
        expect(screen.getByText("Summaries")).toHaveStyle({
            color: colors.cardForeground,
            fontSize: 16,
            fontFamily: fonts.emphasis,
        });
    });

    test("shows only the Bill content by default", () => {
        renderTabs();
        expect(screen.getByText("Bill content")).toBeTruthy();
        expect(screen.queryByText("Votes content")).toBeNull();
        expect(screen.queryByText("Summaries content")).toBeNull();
    });

    test("pressing the Votes tab shows only the Votes content and selects that tab", () => {
        renderTabs();
        fireEvent.press(screen.getByTestId("tab-votes"));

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
