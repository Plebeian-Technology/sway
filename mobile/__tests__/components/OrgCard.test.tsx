// @lat: [[mobile-jest-first-pass-test-notes#OrgCard.test.tsx / OrgDetailScreen.test.tsx]]

// ── Fake modules. These have to be declared before the imports ───────────────

jest.mock("../../src/theme/ThemeProvider", () => ({
    useTheme: () => ({ colorScheme: "light" }),
    ThemeProvider: ({ children }: { children: React.ReactNode }) => children,
}));

jest.mock("expo-haptics", () => ({
    impactAsync: jest.fn(async () => {}),
    ImpactFeedbackStyle: { Light: "Light" },
}));

// Fake API client. useOrganizationFollow calls it only on a tap, never on mount.
jest.mock("../../src/api/client", () => ({
    apiClient: {
        get: jest.fn(),
        post: jest.fn(),
        patch: jest.fn(),
        delete: jest.fn(),
    },
}));

import React from "react";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import { render, screen } from "@testing-library/react-native";
import { ThemeProvider } from "../../src/theme/ThemeProvider";
import { OrgCard } from "../../src/components/OrgCard";

const wrap = (ui: React.ReactElement) => render(<ThemeProvider initialMode="light">{ui}</ThemeProvider>);

const BASE_ORG = {
    id: 7,
    name: "Civic Alliance",
    sway_locale_slug: "baltimore-maryland-united_states",
};

describe("OrgCard (Phase 35 D-09 Card-primitive refactor + Phase 61 follow restore)", () => {
    test("renders org name", () => {
        wrap(<OrgCard org={BASE_ORG} onPress={() => {}} />);
        expect(screen.getByText("Civic Alliance")).toBeTruthy();
    });

    test("renders locale name in title case when sway_locale_slug is available", () => {
        wrap(<OrgCard org={BASE_ORG} onPress={() => {}} />);
        expect(screen.getByText("Baltimore, Maryland")).toBeTruthy();
        expect(screen.queryByText("baltimore-maryland-united_states")).toBeNull();
    });

    test("title-cases a single lowercase city slug like baltimore", () => {
        wrap(<OrgCard org={{ ...BASE_ORG, sway_locale_slug: "baltimore" }} onPress={() => {}} />);
        expect(screen.getByText("Baltimore")).toBeTruthy();
    });

    test("formats fallback slug 'congress' as U.S. Congress", () => {
        wrap(<OrgCard org={{ ...BASE_ORG, sway_locale_slug: "congress" }} onPress={() => {}} />);
        expect(screen.getByText("U.S. Congress")).toBeTruthy();
        expect(screen.queryByText("Congress")).toBeNull();
    });

    test("renders no follower count", () => {
        wrap(<OrgCard org={BASE_ORG} onPress={() => {}} />);
        expect(screen.queryByTestId(`org-card-follower-count-${BASE_ORG.id}`)).toBeNull();
        expect(screen.queryByText(/follower/)).toBeNull();
    });

    test("shows 'Track' CTA for signed-in not-tracking user (REQ-8)", () => {
        wrap(<OrgCard org={BASE_ORG} onPress={() => {}} isSignedIn={true} initialFollowId={null} />);
        expect(screen.getByTestId(`org-card-follow-btn-${BASE_ORG.id}`)).toBeTruthy();
        expect(screen.getByText("Track")).toBeTruthy();
    });

    test("member (isMember=true) shows Member label + Preferences, NO track/untrack (D-04)", () => {
        wrap(<OrgCard org={BASE_ORG} onPress={() => {}} isSignedIn={true} isMember={true} initialFollowId={null} />);
        expect(screen.getByText("Member")).toBeTruthy();
        expect(screen.queryByText("Track")).toBeNull();
        expect(screen.queryByText("Tracking")).toBeNull();
    });

    test("snapshot matches (signed-out view)", () => {
        const { toJSON } = wrap(<OrgCard org={BASE_ORG} onPress={() => {}} isSignedIn={false} />);
        expect(toJSON()).toMatchSnapshot();
    });
});

describe("OrgCard managed label", () => {
    test("shows the managed label for an organization that manages its positions on Sway", () => {
        wrap(<OrgCard org={{ ...BASE_ORG, managed_on_sway: true }} onPress={() => {}} />);
        expect(screen.getByText(PARITY_COPY.orgs.managedOnSway("Civic Alliance"))).toBeTruthy();
    });

    test("shows no managed label for an unmanaged organization", () => {
        wrap(<OrgCard org={{ ...BASE_ORG, managed_on_sway: false }} onPress={() => {}} />);
        expect(screen.queryByText(PARITY_COPY.orgs.managedOnSway("Civic Alliance"))).toBeNull();
    });
});
