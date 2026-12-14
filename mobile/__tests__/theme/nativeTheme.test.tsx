import React from "react";
import { Text } from "react-native";
import { render, screen, fireEvent, setupAllComponents } from "react-native-css-interop/test";
import { ThemeProvider, ThemeSurface, useTheme } from "../../src/theme/ThemeProvider";
// oxlint-disable-next-line @typescript-eslint/no-require-imports
const { colors, fontFamily, borderRadius } = require("../../tailwind.config").theme.extend;

function Toggle() {
    const { setThemeId } = useTheme();
    return <Text onPress={() => setThemeId("protocol")}>Change design</Text>;
}

it("applies the design to NativeWind text and surfaces without remounting the screen", () => {
    setupAllComponents();
    const css = `
        .font-heading { font-family: ${fontFamily.heading[0]}; }
        .rounded-card { border-radius: ${borderRadius.card}; }
        .text-foreground-light { color: ${colors.foreground.light.replace("<alpha-value>", "1")}; }
    `;
    render(
        <ThemeProvider>
            <ThemeSurface>
                <Text testID="heading" className="font-heading text-foreground-light rounded-card">
                    Bills
                </Text>
                <Toggle />
            </ThemeSurface>
        </ThemeProvider>,
        { css },
    );
    const heading = screen.getByTestId("heading");
    expect(heading).toHaveStyle({ fontFamily: "OpenSans-SemiBold", borderRadius: 6 });
    fireEvent.press(screen.getByText("Change design"));
    expect(heading).toHaveStyle({
        fontFamily: "MozillaHeadline-SemiBold",
        borderRadius: 4,
        color: "rgba(11, 26, 47, 1)",
    });
});
