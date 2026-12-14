import React from "react";
import { ActionSheetIOS, Platform } from "react-native";
import { act, fireEvent, render, screen, within } from "@testing-library/react-native";
import { NavigationContainer } from "@react-navigation/native";

let mockUser: Record<string, unknown> = { id: 1 };
jest.mock("../../src/hooks/useUserProfile", () => ({
    useUserProfile: () => ({ user: mockUser, loading: false, refresh: jest.fn() }),
}));

const mockSignOut = jest.fn<Promise<void>, []>();
const mockSignOutAll = jest.fn();
jest.mock("../../src/hooks/useSession", () => ({
    useSession: () => ({ signOut: mockSignOut, signOutAll: mockSignOutAll }),
}));

const mockRefetch = jest.fn(async () => true);
let mockBootstrapCtx: {
    bootstrap: {
        locale: { id: number; name: string } | null;
        sway_locales: { id: number; name: string }[];
    } | null;
    selectedSwayLocaleId: number | null;
    refetch: typeof mockRefetch;
} | null = {
    bootstrap: {
        locale: { id: 1, name: "baltimore-maryland-united_states" },
        sway_locales: [
            { id: 1, name: "baltimore-maryland-united_states" },
            { id: 2, name: "maryland-maryland-united_states" },
            { id: 3, name: "congress-congress-united_states" },
        ],
    },
    selectedSwayLocaleId: null,
    refetch: mockRefetch,
};
jest.mock("../../src/hooks/useBootstrap", () => ({
    useOptionalBootstrap: () => mockBootstrapCtx,
}));

jest.mock("../../src/theme/ThemeProvider", () => ({
    useTheme: () => ({ colorScheme: "light" }),
}));

jest.mock("../../src/navigation/FeedStack", () => {
    const { View } = require("react-native");
    return () => <View />;
});
jest.mock("../../src/navigation/HomeStack", () => {
    const { View } = require("react-native");
    return () => <View />;
});
jest.mock("../../src/navigation/BillsStack", () => {
    const { View } = require("react-native");
    return () => <View />;
});
jest.mock("../../src/navigation/LegislatorsStack", () => {
    const { View } = require("react-native");
    return () => <View />;
});
jest.mock("../../src/navigation/OrgsStack", () => {
    const { View } = require("react-native");
    return () => <View />;
});
jest.mock("../../src/navigation/ProfileStack", () => {
    const { View } = require("react-native");
    return () => <View />;
});
jest.mock("../../src/navigation/AdminStack", () => {
    const { View } = require("react-native");
    return () => <View />;
});

import AppDrawer from "../../src/navigation/AppDrawer";

const renderDrawer = () =>
    render(
        <NavigationContainer>
            <AppDrawer />
        </NavigationContainer>,
    );

// @lat: [[mobile-tab-navigation-architecture#AppDrawer#Sign Out stays below the drawer links]]
it("signs out of the current device from the drawer and disables the action while it runs", async () => {
    mockUser = { id: 1 };
    let finishSignOut!: () => void;
    mockSignOut.mockImplementationOnce(
        () =>
            new Promise((resolve) => {
                finishSignOut = resolve;
            }),
    );
    renderDrawer();
    const button = () => screen.getByTestId("drawer-sign-out", { includeHiddenElements: true });
    expect(button().props).toEqual(
        expect.objectContaining({ accessibilityRole: "button", accessibilityLabel: "Sign Out" }),
    );

    fireEvent.press(button());

    expect(mockSignOut).toHaveBeenCalledTimes(1);
    expect(mockSignOutAll).not.toHaveBeenCalled();
    expect(button()).toBeDisabled();
    expect(button().props.accessibilityState.busy).toBe(true);

    fireEvent.press(button());
    expect(mockSignOut).toHaveBeenCalledTimes(1);

    await act(async () => finishSignOut());
    expect(button()).toBeEnabled();
});

// @lat: [[mobile-admin-area#The drawer entry]]
// @lat: [[mobile-admin-area#The drawer locale switcher]]
describe("AppDrawer admin entry", () => {
    beforeEach(() => {
        jest.clearAllMocks();
        mockBootstrapCtx = {
            bootstrap: {
                locale: { id: 1, name: "baltimore-maryland-united_states" },
                sway_locales: [
                    { id: 1, name: "baltimore-maryland-united_states" },
                    { id: 2, name: "maryland-maryland-united_states" },
                    { id: 3, name: "congress-congress-united_states" },
                ],
            },
            selectedSwayLocaleId: null,
            refetch: mockRefetch,
        };
    });

    it("shows an Admin item and locale switcher when the user is a Sway admin", () => {
        mockUser = { id: 1, is_sway_admin: true };
        renderDrawer();

        const item = screen.getByTestId("drawer-item-admin", { includeHiddenElements: true });
        expect(within(item).getByText("Admin", { includeHiddenElements: true })).toBeTruthy();
        expect(within(item).getByTestId("lucide-shieldcheck", { includeHiddenElements: true })).toBeTruthy();

        const picker = screen.getByTestId("drawer-admin-locale-picker", { includeHiddenElements: true });
        expect(
            within(picker).getByText("Baltimore, Maryland, United States", { includeHiddenElements: true }),
        ).toBeTruthy();
    });

    it("lets an admin switch the active Sway locale from the drawer", () => {
        mockUser = { id: 1, is_sway_admin: true };
        const sheetSpy = jest
            .spyOn(ActionSheetIOS, "showActionSheetWithOptions")
            .mockImplementation((_options, callback) => {
                callback(2);
            });
        const origOS = Platform.OS;
        Object.defineProperty(Platform, "OS", { value: "ios", configurable: true });

        try {
            renderDrawer();
            fireEvent.press(screen.getByTestId("drawer-locale-picker-trigger", { includeHiddenElements: true }));

            expect(sheetSpy).toHaveBeenCalledWith(
                expect.objectContaining({
                    options: [
                        "Cancel",
                        "Baltimore, Maryland, United States",
                        "Maryland, United States",
                        "U.S. Congress",
                    ],
                    cancelButtonIndex: 0,
                }),
                expect.any(Function),
            );
            expect(mockRefetch).toHaveBeenCalledWith(2);
        } finally {
            sheetSpy.mockRestore();
            Object.defineProperty(Platform, "OS", { value: origOS, configurable: true });
        }
    });

    it("shows no Admin item and no drawer locale switcher when the profile has no is_sway_admin key", () => {
        mockUser = { id: 1 };
        renderDrawer();

        expect(screen.getByTestId("drawer-item-profile", { includeHiddenElements: true })).toBeTruthy();
        expect(screen.queryByTestId("drawer-item-admin", { includeHiddenElements: true })).toBeNull();
        expect(screen.queryByTestId("drawer-admin-locale-picker", { includeHiddenElements: true })).toBeNull();
    });
});
