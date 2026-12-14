import { useTheme } from "./ThemeProvider";
import { designs } from "./design";
import { shadowBold } from "./effects";

const shadows = { light: shadowBold("light"), dark: shadowBold("dark") };

export function useThemeStyles() {
    const { themeId = "sway", colorScheme } = useTheme();
    const { palette, fonts, radii } = designs[themeId];
    return {
        colorScheme,
        protocol: themeId === "protocol",
        colors: palette[colorScheme],
        fonts,
        radii,
        shadow: themeId === "protocol" ? null : shadows[colorScheme],
    };
}
