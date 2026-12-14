// @lat: [[locale-name-is-derived#A locale's name is derived, not stored#Mobile locale formatting parity]]

import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";

export const CONGRESS_SWAY_LOCALE_NAME = "congress-congress-united_states";

export interface Locale {
    id: number;
    name: string;
    city: string;
    region_code: string;
    region_name: string;
    country: string;
    icon_url: string;
    time_zone: string;
    current_session_start_date: string;
    generic_portal_urls?: string[];
}

const titleizeChunk = (chunk: string): string => {
    if (!chunk) return "";
    return chunk
        .toLowerCase()
        .split("_")
        .filter(Boolean)
        .map((w) => w[0].toUpperCase() + w.slice(1))
        .join(" ");
};

export const isCongressLocale = (locale: Locale | string | undefined): boolean => {
    if (!locale) return false;
    const raw = typeof locale === "string" ? locale : locale.name;
    if (!raw) return false;
    const normalized = raw.trim().toLowerCase();
    return normalized === CONGRESS_SWAY_LOCALE_NAME || normalized === "congress";
};

export const resolveSelectedLocaleId = (
    selectedSwayLocaleId: number | null | undefined,
    swayLocales: Pick<Locale, "id">[] | undefined,
): number | null => {
    if (selectedSwayLocaleId != null && selectedSwayLocaleId > 0) {
        if (!swayLocales || swayLocales.length === 0 || swayLocales.some((l) => l.id === selectedSwayLocaleId)) {
            return selectedSwayLocaleId;
        }
    }
    return null;
};

export const resolveActiveLocaleId = (
    selectedSwayLocaleId: number | null | undefined,
    swayLocales: Pick<Locale, "id">[] | undefined,
    fallbackLocaleId: number | null | undefined,
): number => resolveSelectedLocaleId(selectedSwayLocaleId, swayLocales) ?? fallbackLocaleId ?? 0;

export const toFormattedLocaleName = (name: string | undefined, includeCountry = true): string => {
    if (!name) return "";
    if (isCongressLocale(name)) return "U.S. Congress";

    const chunks = name.split("-").map(titleizeChunk);
    const limited = includeCountry ? chunks : chunks.slice(0, 2);
    const unique = Array.from(new Set(limited));
    return unique.join(", ");
};

export const localeLabelFor = (
    locales: Pick<Locale, "id" | "name">[] | undefined,
    swayLocaleId: number | null | undefined,
    fallbackSlug?: string | null,
): string | undefined => {
    if (swayLocaleId === null) return PARITY_COPY.orgs.globalScope;
    const match = locales?.find((locale) => locale.id === swayLocaleId);
    if (match) return toFormattedLocaleName(match.name, false);
    return fallbackSlug ? toFormattedLocaleName(fallbackSlug, false) : undefined;
};
