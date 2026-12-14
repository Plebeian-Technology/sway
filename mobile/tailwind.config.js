// @lat: [[theme-tokens#Native Protocol styling]]
const dual = (key) => {
    const value = `rgb(var(--color-${key}) / <alpha-value>)`;
    return { light: value, dark: value };
};

module.exports = {
    content: ["./src/**/*.{ts,tsx}", "./App.tsx"],
    presets: [require("nativewind/preset")],
    darkMode: "class",
    theme: {
        extend: {
            colors: {
                dominant: dual("background"),
                secondary: dual("secondary"),
                accent: dual("primary"),
                destructive: dual("destructive"),
                foreground: dual("foreground"),
                "muted-foreground": dual("mutedForeground"),
                border: dual("border"),
                "border-soft": dual("borderSoft"),
                "vote-for": dual("voteFor"),
                "vote-against": dual("voteAgainst"),
                "surface-3": dual("surface3"),
                warning: "rgb(var(--color-warning) / <alpha-value>)",

                card: dual("card"),
                "card-foreground": dual("cardForeground"),
                popover: dual("popover"),
                "popover-foreground": dual("popoverForeground"),
                "primary-foreground": dual("primaryForeground"),
                "secondary-foreground": dual("secondaryForeground"),
                muted: dual("muted"),
                "accent-foreground": dual("accentForeground"),
                "border-strong": dual("borderStrong"),
                input: dual("input"),
                ring: dual("ring"),
                success: dual("success"),
                "success-foreground": dual("successForeground"),
                "warning-foreground": dual("warningForeground"),
                info: dual("info"),
                "info-foreground": dual("infoForeground"),
                "surface-1": dual("surface1"),
                "surface-2": dual("surface2"),
                highlight: dual("accent"),
            },
            fontFamily: {
                heading: ["var(--font-heading)"],
                "open-sans-light": ["var(--font-body)"],
                "open-sans": ["var(--font-regular)"],
                "open-sans-semibold": ["var(--font-emphasis)"],
            },
            fontSize: {
                xs: ["12px", { lineHeight: "1.5" }],
                sm: ["14px", { lineHeight: "1.4" }],
                base: ["16px", { lineHeight: "1.5" }],
                lg: ["18px", { lineHeight: "1.4" }],
                xl: ["20px", { lineHeight: "1.25" }],
                "2xl": ["24px", { lineHeight: "1.25" }],
                "3xl": ["30px", { lineHeight: "1.2" }],
            },
            borderWidth: {
                DEFAULT: "1px",
                calm: "1px",
            },
            borderRadius: {
                DEFAULT: "var(--radius)",
                sm: "var(--radius-small)",
                md: "var(--radius-input)",
                lg: "var(--radius)",
                xl: "var(--radius)",
                card: "var(--radius)",
                full: "9999px",
            },
        },
    },
    plugins: [],
};
