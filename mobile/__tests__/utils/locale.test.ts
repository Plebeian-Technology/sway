import {
    CONGRESS_SWAY_LOCALE_NAME,
    isCongressLocale,
    Locale,
    localeLabelFor,
    resolveActiveLocaleId,
    resolveSelectedLocaleId,
    toFormattedLocaleName,
} from "../../src/utils/locale";

describe("mobile locale utils", () => {
    const mockLocale: Locale = {
        id: 1,
        name: "congress-congress-united_states",
        city: "congress",
        region_code: "congress",
        region_name: "congress",
        country: "united_states",
        icon_url: "",
        time_zone: "America/New_York",
        current_session_start_date: "2025-01-03",
    };

    const mockBaltimoreLocale: Locale = {
        id: 2,
        name: "baltimore-maryland-united_states",
        city: "baltimore",
        region_code: "MD",
        region_name: "maryland",
        country: "united_states",
        icon_url: "",
        time_zone: "America/New_York",
        current_session_start_date: "2024-12-05",
    };

    describe("CONGRESS_SWAY_LOCALE_NAME", () => {
        it("pins the literal congress slug", () => {
            expect(CONGRESS_SWAY_LOCALE_NAME).toBe("congress-congress-united_states");
        });
    });

    describe("isCongressLocale", () => {
        it("identifies congress locale from string", () => {
            expect(isCongressLocale("congress-congress-united_states")).toBe(true);
            expect(isCongressLocale("congress")).toBe(true);
            expect(isCongressLocale("Congress")).toBe(true);
            expect(isCongressLocale("CONGRESS")).toBe(true);
            expect(isCongressLocale("baltimore-maryland-united_states")).toBe(false);
        });

        it("identifies congress locale from Locale object", () => {
            expect(isCongressLocale(mockLocale)).toBe(true);
            expect(isCongressLocale(mockBaltimoreLocale)).toBe(false);
        });

        it("returns false for undefined", () => {
            expect(isCongressLocale(undefined)).toBe(false);
        });
    });

    describe("toFormattedLocaleName", () => {
        it("formats congress locale and single-segment congress slug as U.S. Congress", () => {
            expect(toFormattedLocaleName("congress-congress-united_states")).toBe("U.S. Congress");
            expect(toFormattedLocaleName("congress", false)).toBe("U.S. Congress");
            expect(toFormattedLocaleName("Congress")).toBe("U.S. Congress");
        });

        it("formats standard locale with and without country", () => {
            expect(toFormattedLocaleName("baltimore-maryland-united_states", true)).toBe(
                "Baltimore, Maryland, United States",
            );
            expect(toFormattedLocaleName("baltimore-maryland-united_states", false)).toBe("Baltimore, Maryland");
        });

        it("handles empty or undefined input", () => {
            expect(toFormattedLocaleName(undefined)).toBe("");
            expect(toFormattedLocaleName("")).toBe("");
        });
    });

    describe("localeLabelFor", () => {
        it("resolves and title-cases a matching locale from sway_locales", () => {
            expect(localeLabelFor([mockLocale, mockBaltimoreLocale], 2, "baltimore")).toBe("Baltimore, Maryland");
            expect(localeLabelFor([mockLocale, mockBaltimoreLocale], 1, "congress")).toBe("U.S. Congress");
        });

        it("title-cases the fallback slug and formats congress when the locale id is not in sway_locales", () => {
            expect(localeLabelFor([mockLocale], 99, "baltimore")).toBe("Baltimore");
            expect(localeLabelFor(undefined, undefined, "congress")).toBe("U.S. Congress");
            expect(localeLabelFor(undefined, undefined, "baltimore-maryland-united_states")).toBe(
                "Baltimore, Maryland",
            );
            expect(localeLabelFor([], 99, null)).toBeUndefined();
        });
    });

    describe("resolveSelectedLocaleId and resolveActiveLocaleId", () => {
        const locales = [{ id: 1 }, { id: 2 }];

        it("keeps selectedSwayLocaleId when present in swayLocales", () => {
            expect(resolveSelectedLocaleId(2, locales)).toBe(2);
            expect(resolveActiveLocaleId(2, locales, 1)).toBe(2);
        });

        it("keeps selectedSwayLocaleId optimistically while swayLocales is empty or undefined", () => {
            expect(resolveSelectedLocaleId(2, undefined)).toBe(2);
            expect(resolveSelectedLocaleId(2, [])).toBe(2);
            expect(resolveActiveLocaleId(2, undefined, 1)).toBe(2);
            expect(resolveActiveLocaleId(2, [], 1)).toBe(2);
        });

        it("falls back when selectedSwayLocaleId is stale, null, or non-positive", () => {
            expect(resolveSelectedLocaleId(99, locales)).toBeNull();
            expect(resolveActiveLocaleId(99, locales, 1)).toBe(1);
            expect(resolveActiveLocaleId(null, locales, 1)).toBe(1);
            expect(resolveActiveLocaleId(0, [], 1)).toBe(1);
            expect(resolveActiveLocaleId(99, locales, null)).toBe(0);
        });
    });
});
