/**
 * NewPositionModal — written to pass against the finished component.
 */
import React from "react";
import { Platform } from "react-native";
import { fireEvent, render, screen } from "@testing-library/react-native";

import { ThemeProvider } from "../../src/theme/ThemeProvider";

const mockPropose = jest.fn();
jest.mock("../../src/hooks/useOrganizationPositions", () => ({
    useOrganizationPositions: () => ({
        positions: [],
        loading: false,
        error: null,
        refresh: jest.fn(),
        propose: mockPropose,
        busy: false,
    }),
}));

jest.mock("../../src/hooks/useBootstrap", () => ({
    useOptionalBootstrap: () => ({ selectedSwayLocaleId: 12 }),
}));

jest.mock("../../src/hooks/useBills", () => ({
    useBills: jest.fn(() => ({
        data: [
            { id: 1, external_id: "HB0001", title: "Test Bill One" },
            { id: 2, external_id: "SB0002", title: "Test Bill Two" },
        ],
        loading: false,
        error: null,
        refresh: jest.fn(),
    })),
}));

jest.mock("expo-haptics", () => ({
    impactAsync: jest.fn(async () => {}),
    ImpactFeedbackStyle: { Light: "Light" },
}));

import { useBills } from "../../src/hooks/useBills";
import { NewPositionModal } from "../../src/components/NewPositionModal";

const wrap = (ui: React.ReactElement) => render(<ThemeProvider initialMode="light">{ui}</ThemeProvider>);

describe("NewPositionModal", () => {
    beforeEach(() => {
        mockPropose.mockReset();
    });

    test("uses the selected locale for a global organization and the local chapter's own locale", () => {
        wrap(<NewPositionModal visible onClose={jest.fn()} orgId={1} membershipId={12} swayLocaleId={null} />);
        expect(useBills).toHaveBeenLastCalledWith(12, { enabled: true });
        wrap(<NewPositionModal visible onClose={jest.fn()} orgId={2} membershipId={13} swayLocaleId={4} />);
        expect(useBills).toHaveBeenLastCalledWith(4, { enabled: true });
    });

    test("switches a global proposal to another jurisdiction and clears the previous bill", () => {
        const locales = [
            { id: 12, name: "baltimore-maryland-united_states" },
            { id: 21, name: "maryland-maryland-united_states" },
        ];
        wrap(
            <NewPositionModal
                visible
                onClose={jest.fn()}
                orgId={1}
                membershipId={12}
                swayLocaleId={null}
                positionLocales={locales}
            />,
        );
        fireEvent.press(screen.getByTestId("bill-picker-item-1"));
        expect(screen.getByText(/Selected: HB0001/)).toBeTruthy();
        fireEvent.press(screen.getByLabelText("Maryland"));
        expect(useBills).toHaveBeenLastCalledWith(21, { enabled: true });
        expect(screen.queryByText(/Selected: HB0001/)).toBeNull();
    });

    test("module exports NewPositionModal", () => {
        expect(NewPositionModal).toBeDefined();
    });

    test("renders with testID new-position-modal when visible", () => {
        wrap(<NewPositionModal visible={true} onClose={jest.fn()} orgId={1} membershipId={12} />);
        expect(screen.getByTestId("new-position-modal")).toBeTruthy();
    });

    test("has presentationStyle guard on iOS (Modal present, no crash)", () => {
        const originalOS = Platform.OS;
        (Platform as { OS: string }).OS = "ios";
        wrap(<NewPositionModal visible={true} onClose={jest.fn()} orgId={1} membershipId={12} />);
        expect(screen.getByTestId("new-position-modal")).toBeTruthy();
        (Platform as { OS: string }).OS = originalOS;
    });

    test("renders summary FormField", () => {
        wrap(<NewPositionModal visible={true} onClose={jest.fn()} orgId={1} membershipId={12} />);
        expect(screen.getByTestId("new-position-summary")).toBeTruthy();
    });

    test("renders FOR (Supports) and AGAINST (Opposes) toggle Pressables", () => {
        wrap(<NewPositionModal visible={true} onClose={jest.fn()} orgId={1} membershipId={12} />);
        expect(screen.getByText("Supports")).toBeTruthy();
        expect(screen.getByText("Opposes")).toBeTruthy();
    });

    test("renders bill list items from mocked useBills", () => {
        wrap(<NewPositionModal visible={true} onClose={jest.fn()} orgId={1} membershipId={12} />);
        expect(screen.getByText("Test Bill One")).toBeTruthy();
        expect(screen.getByText("Test Bill Two")).toBeTruthy();
    });

    test("renders submit Pressable with correct label", () => {
        wrap(<NewPositionModal visible={true} onClose={jest.fn()} orgId={1} membershipId={12} />);
        expect(screen.getByText("Propose position")).toBeTruthy();
    });
});
