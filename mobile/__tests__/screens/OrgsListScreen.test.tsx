// @lat: [[mobile-jest-first-pass-test-notes#OrgsListScreen.test.tsx]]

// ── Hoisted mocks (must precede import) ──────────────────────────────────────

const mockUseOrganizations = jest.fn();
jest.mock("../../src/hooks/useOrganizations", () => ({
    useOrganizations: (filters: unknown) => mockUseOrganizations(filters),
}));

const mockUseBootstrap = jest.fn();
jest.mock("../../src/hooks/useBootstrap", () => ({
    useBootstrap: () => mockUseBootstrap(),
}));

jest.mock("../../src/theme/ThemeProvider", () => ({
    useTheme: () => ({ colorScheme: "light" }),
    ThemeProvider: ({ children }: { children: React.ReactNode }) => children,
}));

jest.mock("react-native-safe-area-context", () => ({
    useSafeAreaInsets: () => ({ top: 0, bottom: 0, left: 0, right: 0 }),
    SafeAreaProvider: ({ children }: { children: React.ReactNode }) => children,
}));

jest.mock("expo-haptics", () => ({
    impactAsync: jest.fn(async () => {}),
    ImpactFeedbackStyle: { Light: "Light" },
}));

jest.mock("../../src/components/SkeletonCard", () => {
    /* oxlint-disable @typescript-eslint/no-require-imports */
    const ReactMod = require("react");
    const RNMod = require("react-native");
    /* oxlint-enable @typescript-eslint/no-require-imports */
    return {
        SkeletonCard: ({ testID }: { testID?: string }) =>
            ReactMod.createElement(RNMod.View, { testID: testID ?? "skeleton-card" }),
        default: ({ testID }: { testID?: string }) =>
            ReactMod.createElement(RNMod.View, { testID: testID ?? "skeleton-card" }),
    };
});

import React from "react";
import { ActionSheetIOS } from "react-native";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import { fireEvent, render, screen } from "@testing-library/react-native";
import OrgsListScreen from "../../src/screens/OrgsListScreen";

function makeNav() {
    return { navigate: jest.fn(), getParent: jest.fn(() => ({ navigate: jest.fn() })) };
}

const BASE_BOOTSTRAP = {
    locale: { id: 1, name: "baltimore-maryland-united_states" },
    sway_locales: [{ id: 1, name: "baltimore-maryland-united_states" }],
};

const ORG_1 = { id: 1, name: "Alpha Org", sway_locale_slug: "baltimore-maryland-united_states" };
const ORG_2 = { id: 2, name: "Beta Org", sway_locale_slug: "baltimore-maryland-united_states" };

function mockOnlineOrgs(orgs: unknown[], loading = false) {
    mockUseOrganizations.mockReturnValue({
        data: { organizations: orgs, applied_filters: { locale_id: "1" } },
        loading,
        error: null,
        refresh: jest.fn(),
        isOnline: true,
    });
}

describe("OrgsListScreen (Phase 35 parity rebuild — RED)", () => {
    beforeEach(() => {
        mockUseOrganizations.mockReset();
        mockUseBootstrap.mockReset();
        mockUseBootstrap.mockReturnValue({ bootstrap: BASE_BOOTSTRAP, loading: false });
    });

    test("renders title 'Organizations'", () => {
        mockOnlineOrgs([ORG_1]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByText("Organizations")).toBeTruthy();
    });

    test("keeps the header title a plain heading with no scroll-to-top control", () => {
        mockOnlineOrgs([ORG_1]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByTestId("orgs-brand-header")).toBeTruthy();
        expect(screen.getByRole("header", { name: "Organizations" })).toBeTruthy();
        expect(screen.queryByTestId("brand-header-title-button")).toBeNull();
        expect(screen.queryByRole("button", { name: /scroll to top/i })).toBeNull();
    });

    test("renders testID='locale-picker-trigger' (SwayLocalePickerSheet header)", () => {
        mockOnlineOrgs([ORG_1]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByTestId("locale-picker-trigger")).toBeTruthy();
    });

    test("does NOT render testID='org-filter-bar' (OrgFilterBar removed per D-06)", () => {
        mockOnlineOrgs([ORG_1]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.queryByTestId("org-filter-bar")).toBeNull();
    });

    test("does NOT render any element with text 'Following' (follow model ripped per D-07)", () => {
        mockOnlineOrgs([ORG_1]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.queryByText(/Following/i)).toBeNull();
    });

    test("renders testID='orgs-list' FlatList when orgs are present", () => {
        mockOnlineOrgs([ORG_1, ORG_2]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByTestId("orgs-list")).toBeTruthy();
    });

    test("labels a global organization in the selected locale", () => {
        mockOnlineOrgs([{ id: 3, name: "Global Alliance", sway_locale_id: null, sway_locale_slug: null }]);
        render(<OrgsListScreen navigation={makeNav()} />);

        expect(screen.getByText("Global")).toBeTruthy();
    });

    test("renders testID='orgs-empty-state' when orgs list is empty", () => {
        mockOnlineOrgs([]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByTestId("orgs-empty-state")).toBeTruthy();
        expect(screen.queryByTestId("orgs-list-loading")).toBeNull();
    });

    test("renders loading skeletons instead of empty state while loading with no organizations", () => {
        mockUseOrganizations.mockReturnValue({
            data: null,
            loading: true,
            error: null,
            refresh: jest.fn(),
            isOnline: true,
        });
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByTestId("orgs-list-loading")).toBeTruthy();
        expect(screen.getAllByTestId("skeleton-card")).toHaveLength(3);
        expect(screen.queryByTestId("orgs-empty-state")).toBeNull();
    });

    test("snapshot: empty state", () => {
        mockOnlineOrgs([]);
        const { toJSON } = render(<OrgsListScreen navigation={makeNav()} />);
        expect(toJSON()).toMatchSnapshot();
    });
});

describe("OrgsListScreen affiliation notice", () => {
    beforeEach(() => {
        mockUseBootstrap.mockReturnValue({ bootstrap: BASE_BOOTSTRAP, loading: false });
    });

    test("shows the notice above the list", () => {
        mockOnlineOrgs([ORG_1]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByText(PARITY_COPY.orgs.listNotice)).toBeTruthy();
    });

    test("shows the notice with an empty list", () => {
        mockOnlineOrgs([]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByText(PARITY_COPY.orgs.listNotice)).toBeTruthy();
    });

    test("renders organization locale names in title case", () => {
        mockOnlineOrgs([{ id: 1, name: "Alpha Org", sway_locale_id: 1, sway_locale_slug: "baltimore" }]);
        render(<OrgsListScreen navigation={makeNav()} />);
        expect(screen.getByText("Baltimore, Maryland")).toBeTruthy();
        expect(screen.queryByText("baltimore")).toBeNull();
    });

    test("changing the locale updates global bootstrap state and follows selectedSwayLocaleId", () => {
        const refetch = jest.fn(async () => true);
        mockUseBootstrap.mockReturnValue({
            bootstrap: {
                locale: { id: 1, name: "baltimore-maryland-united_states" },
                sway_locales: [
                    { id: 1, name: "baltimore-maryland-united_states" },
                    { id: 2, name: "maryland-maryland-united_states" },
                ],
            },
            loading: false,
            selectedSwayLocaleId: null,
            refetch,
        });
        mockOnlineOrgs([ORG_1]);
        const { rerender } = render(<OrgsListScreen navigation={makeNav()} />);

        const spy = jest.spyOn(ActionSheetIOS, "showActionSheetWithOptions").mockImplementationOnce((_opts, cb) => {
            cb(2);
        });
        fireEvent.press(screen.getByTestId("locale-picker-trigger"));
        spy.mockRestore();

        expect(refetch).toHaveBeenCalledWith(2);
        expect(mockUseOrganizations).toHaveBeenLastCalledWith({ swayLocaleId: 2 });

        mockUseBootstrap.mockReturnValue({
            bootstrap: {
                locale: { id: 1, name: "baltimore-maryland-united_states" },
                sway_locales: [
                    { id: 1, name: "baltimore-maryland-united_states" },
                    { id: 2, name: "maryland-maryland-united_states" },
                ],
            },
            loading: false,
            selectedSwayLocaleId: 2,
            refetch,
        });
        rerender(<OrgsListScreen navigation={makeNav()} />);

        mockUseBootstrap.mockReturnValue({
            bootstrap: {
                locale: { id: 1, name: "baltimore-maryland-united_states" },
                sway_locales: [
                    { id: 1, name: "baltimore-maryland-united_states" },
                    { id: 2, name: "maryland-maryland-united_states" },
                ],
            },
            loading: false,
            selectedSwayLocaleId: 1,
            refetch,
        });
        rerender(<OrgsListScreen navigation={makeNav()} />);
        expect(mockUseOrganizations).toHaveBeenLastCalledWith({ swayLocaleId: 1 });
    });

    test("syncs activeLocaleId during render when bootstrap arrives", () => {
        mockUseOrganizations.mockClear();
        mockUseBootstrap.mockReturnValue({ bootstrap: null, loading: true, selectedSwayLocaleId: null });
        mockUseOrganizations.mockReturnValue({
            data: null,
            loading: true,
            error: null,
            refresh: jest.fn(),
            isOnline: true,
        });

        const { rerender } = render(<OrgsListScreen navigation={makeNav()} />);
        expect(mockUseOrganizations).toHaveBeenLastCalledWith({ swayLocaleId: 0 });
        expect(screen.getByTestId("orgs-list-loading")).toBeTruthy();

        mockUseBootstrap.mockReturnValue({ bootstrap: BASE_BOOTSTRAP, loading: false, selectedSwayLocaleId: null });
        mockOnlineOrgs([ORG_1]);
        rerender(<OrgsListScreen navigation={makeNav()} />);

        expect(mockUseOrganizations).toHaveBeenLastCalledWith({ swayLocaleId: 1 });
        expect(screen.getByTestId("locale-picker-trigger").props.accessibilityLabel).toBe(
            "Change locale, currently Baltimore, Maryland, United States",
        );
    });

    test("renders orgs-error-state with Retry calling refetch when bootstrap settles without a locale", () => {
        const refetch = jest.fn(async () => false);
        mockUseBootstrap.mockReturnValue({
            bootstrap: { locale: null, sway_locales: [] },
            loading: false,
            selectedSwayLocaleId: null,
            refetch,
        });
        mockUseOrganizations.mockReturnValue({
            data: null,
            loading: true,
            error: null,
            refresh: jest.fn(),
            isOnline: true,
        });

        render(<OrgsListScreen navigation={makeNav()} />);

        expect(screen.getByTestId("orgs-error-state")).toBeTruthy();
        expect(screen.getByText("Could not load organizations.")).toBeTruthy();
        expect(screen.queryByTestId("orgs-list-loading")).toBeNull();
        expect(screen.queryByTestId("orgs-empty-state")).toBeNull();

        fireEvent.press(screen.getByTestId("orgs-error-state-cta"));
        expect(refetch).toHaveBeenCalledTimes(1);
    });

    test("renders orgs-list-loading while bootstrap is still loading with locale null", () => {
        mockUseBootstrap.mockReturnValue({
            bootstrap: null,
            loading: true,
            selectedSwayLocaleId: null,
            refetch: jest.fn(),
        });
        mockUseOrganizations.mockReturnValue({
            data: null,
            loading: true,
            error: null,
            refresh: jest.fn(),
            isOnline: true,
        });

        render(<OrgsListScreen navigation={makeNav()} />);

        expect(screen.getByTestId("orgs-list-loading")).toBeTruthy();
        expect(screen.queryByTestId("orgs-error-state")).toBeNull();
    });

    test("renders orgs-error-state with Retry calling refresh when useOrganizations fails with no orgs", () => {
        const refresh = jest.fn(async () => {});
        mockUseBootstrap.mockReturnValue({
            bootstrap: BASE_BOOTSTRAP,
            loading: false,
            selectedSwayLocaleId: null,
            refetch: jest.fn(),
        });
        mockUseOrganizations.mockReturnValue({
            data: null,
            loading: false,
            error: new Error("network down"),
            refresh,
            isOnline: false,
        });

        render(<OrgsListScreen navigation={makeNav()} />);

        expect(screen.getByTestId("orgs-error-state")).toBeTruthy();
        expect(screen.getByText("Could not load organizations.")).toBeTruthy();
        expect(screen.queryByTestId("orgs-empty-state")).toBeNull();

        fireEvent.press(screen.getByTestId("orgs-error-state-cta"));
        expect(refresh).toHaveBeenCalledTimes(1);
    });

    test("falls back to bootstrap.locale.id when selectedSwayLocaleId is absent from sway_locales", () => {
        mockUseOrganizations.mockClear();
        mockUseBootstrap.mockReturnValue({
            bootstrap: BASE_BOOTSTRAP,
            loading: false,
            selectedSwayLocaleId: 999,
            refetch: jest.fn(),
        });
        mockOnlineOrgs([ORG_1]);

        render(<OrgsListScreen navigation={makeNav()} />);

        expect(mockUseOrganizations).toHaveBeenCalledWith({ swayLocaleId: 1 });
        expect(mockUseOrganizations).not.toHaveBeenCalledWith({ swayLocaleId: 999 });
    });
});
