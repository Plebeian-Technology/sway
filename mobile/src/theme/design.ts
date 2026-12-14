import { protocolTokens, swayTokens, type SwayColorScheme } from "./tokens";

export const designs = {
    sway: {
        label: "Sway",
        palette: swayTokens,
        fonts: {
            body: "OpenSans-Light",
            regular: "OpenSans-Regular",
            emphasis: "OpenSans-SemiBold",
            heading: "OpenSans-SemiBold",
        },
        radii: { small: 4, input: 5, card: 6, chip: 7, tile: 8, tabs: 10, drawer: 12 },
    },
    protocol: {
        label: "Protocol",
        palette: protocolTokens,
        fonts: {
            body: "MozillaText-Regular",
            regular: "MozillaText-Regular",
            emphasis: "MozillaText-SemiBold",
            heading: "MozillaHeadline-SemiBold",
        },
        radii: { small: 2, input: 4, card: 4, chip: 4, tile: 4, tabs: 4, drawer: 4 },
    },
} as const;

export type ThemeId = keyof typeof designs;
export type Palette = Record<keyof typeof swayTokens.light, string>;

// @lat: [[theme-tokens#Native Protocol styling]]
export function themeVariables(id: ThemeId, scheme: SwayColorScheme) {
    const { palette, fonts, radii } = designs[id];
    const variables: Record<string, string | number> = {
        "--radius": radii.card,
        "--radius-small": radii.small,
        "--radius-input": radii.input,
        "--font-body": fonts.body,
        "--font-regular": fonts.regular,
        "--font-emphasis": fonts.emphasis,
        "--font-heading": fonts.heading,
    };
    for (const [key, value] of Object.entries(palette[scheme])) {
        if (key === "scrim") continue;
        const rgb = Number.parseInt(value.slice(1), 16);
        variables[`--color-${key}`] = `${rgb >> 16} ${(rgb >> 8) & 255} ${rgb & 255}`;
    }
    return variables;
}
