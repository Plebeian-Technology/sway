#!/usr/bin/env node
// @lat: [[theme-tokens#Why the mobile app generates its palette from sway.css]]
import fs from "node:fs";
import path from "node:path";

const THEMES_DIR = "app/frontend/styles/themes";
const OUT = "mobile/src/theme/tokens.ts";
const OUT_CJS = "mobile/src/theme/tokens.js";

const TOKEN_KEYS = [
    "background",
    "foreground",
    "card",
    "card-foreground",
    "popover",
    "popover-foreground",
    "primary",
    "primary-foreground",
    "secondary",
    "secondary-foreground",
    "muted",
    "muted-foreground",
    "accent",
    "accent-foreground",
    "destructive",
    "border",
    "border-soft",
    "border-strong",
    "input",
    "ring",
    "success",
    "success-foreground",
    "warning",
    "warning-foreground",
    "info",
    "info-foreground",
    "surface-1",
    "surface-2",
    "surface-3",
    "vote-for",
    "vote-against",
    "muted-icon",
    "avatar-border",
    "chart-muted",
    "scrim",
];

function kebabToCamel(s) {
    return s.replace(/-([a-z0-9])/g, (_m, c) => c.toUpperCase());
}

function extractBlock(css, headerRegex) {
    const headerMatch = css.match(headerRegex);
    if (!headerMatch) {
        throw new Error(
            `extract_sway_tokens: could not locate block matching ${headerRegex} in ${THEMES_DIR}`,
        );
    }
    const start = headerMatch.index + headerMatch[0].length;
    let depth = 1;
    let i = start;
    while (i < css.length && depth > 0) {
        if (css[i] === "{") depth++;
        else if (css[i] === "}") depth--;
        i++;
    }
    if (depth !== 0) {
        throw new Error(`extract_sway_tokens: unmatched braces after ${headerRegex}`);
    }
    return css.slice(start, i - 1);
}

function parseTokens(block) {
    const out = {};
    const lines = block.split("\n");
    for (const raw of lines) {
        const line = raw.trim();
        const m = line.match(/^--([a-z0-9-]+)\s*:\s*([^;]+);?$/i);
        if (!m) continue;
        const key = m[1];
        const value = m[2].trim();
        out[key] = value;
    }
    return out;
}

function pickColors(parsed) {
    const out = {};
    for (const k of TOKEN_KEYS) {
        if (parsed[k] === undefined) continue;
        if (k !== "scrim" && !/^#[0-9a-f]{6}$/i.test(parsed[k])) {
            throw new Error(`Expected a six-digit hex value for --${k}, got ${parsed[k]}`);
        }
        out[kebabToCamel(k)] = parsed[k];
    }
    return out;
}

function readTheme(id) {
    const css = fs.readFileSync(path.join(THEMES_DIR, `${id}.css`), "utf8");
    const colors = (suffix) => {
        const selector = `[data-theme="${id}"]${suffix}`;
        const header = new RegExp(String.raw`\[data-theme="${id}"\]${suffix ? "\\.dark" : ""}\s*\{`);
        const parsed = parseTokens(extractBlock(css, header));
        const missing = TOKEN_KEYS.filter((key) => parsed[key] === undefined);
        if (missing.length) throw new Error(`${selector} missing colors: ${missing.join(", ")}`);
        return pickColors(parsed);
    };
    return { light: colors(""), dark: colors(".dark") };
}

const header = "// @lat: [[theme-tokens#Why the mobile app generates its palette from sway.css]]";
const themes = { swayTokens: readTheme("sway"), protocolTokens: readTheme("protocol") };
const declarations = Object.entries(themes)
    .map(([name, palette]) => `const ${name} = ${JSON.stringify(palette, null, 4)}`);
fs.mkdirSync(path.dirname(OUT), { recursive: true });
fs.writeFileSync(OUT, [
    header,
    ...declarations.map((line) => `export ${line} as const;\n`),
    "export type SwayColorScheme = keyof typeof swayTokens;",
    "",
].join("\n"));
fs.writeFileSync(OUT_CJS, [
    header,
    ...declarations.map((line) => `${line};\n`),
    "module.exports = { swayTokens, protocolTokens };",
    "",
].join("\n"));
