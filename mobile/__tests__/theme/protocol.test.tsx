import React from "react";
import { Text } from "react-native";
import * as SecureStore from "expo-secure-store";
import { fireEvent, render, screen } from "@testing-library/react-native";
import { ThemeProvider, useTheme } from "../../src/theme/ThemeProvider";
import { useThemeStyles } from "../../src/theme/useThemeStyles";
import { themeVariables } from "../../src/theme/design";
import { protocolTokens, swayTokens } from "../../src/theme/tokens";

function Probe() {
    const { themeId, setMode } = useTheme();
    const { fonts, colors, shadow } = useThemeStyles();
    return (
        <Text
            testID="theme"
            style={[shadow, { color: colors.foreground, fontFamily: fonts.heading }]}
            onPress={() => setMode("dark")}
        >
            {themeId}
        </Text>
    );
}

it("restores Protocol before the first frame and keeps it when appearance changes", () => {
    jest.mocked(SecureStore.getItem).mockReturnValueOnce("protocol");
    render(
        <ThemeProvider>
            <Probe />
        </ThemeProvider>,
    );
    const label = screen.getByTestId("theme");
    expect(label).toHaveTextContent("protocol");
    expect(label).toHaveStyle({ color: protocolTokens.light.foreground, fontFamily: "MozillaHeadline-SemiBold" });
    expect(label).not.toHaveStyle({ shadowColor: "#000000" });
    fireEvent.press(label);
    expect(label).toHaveStyle({ color: protocolTokens.dark.foreground, fontFamily: "MozillaHeadline-SemiBold" });
});

it("falls back to the Sway design for unknown stored preferences", () => {
    jest.mocked(SecureStore.getItem).mockReturnValueOnce("cornerstore");
    render(
        <ThemeProvider>
            <Probe />
        </ThemeProvider>,
    );
    expect(screen.getByTestId("theme")).toHaveStyle({
        color: swayTokens.light.foreground,
        fontFamily: "OpenSans-SemiBold",
    });
});

it.each(["light", "dark"] as const)("shares every %s palette color with NativeWind", (scheme) => {
    const variables = themeVariables("protocol", scheme);
    expect(variables["--font-body"]).toBe("MozillaText-Regular");
    expect(variables["--radius"]).toBe(4);
    for (const [key, value] of Object.entries(protocolTokens[scheme])) {
        if (key === "scrim") continue;
        const rgb = String(variables[`--color-${key}`]).split(" ").map(Number);
        expect(rgb.map((channel) => channel.toString(16).padStart(2, "0")).join("")).toBe(value.slice(1));
    }
});
