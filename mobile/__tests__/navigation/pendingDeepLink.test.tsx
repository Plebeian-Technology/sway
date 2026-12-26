import React from "react";
import { Linking } from "react-native";
import { createNavigationContainerRef, NavigationContainer } from "@react-navigation/native";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react-native";

const mockUseSession = jest.fn();
const mockUseUserProfile = jest.fn();

jest.mock("@react-navigation/native", () => jest.requireActual("@react-navigation/native"));

jest.mock("../../src/api/client", () => ({
    apiClient: { get: jest.fn(), post: jest.fn() },
}));
jest.mock("../../src/hooks/useSession", () => ({ useSession: () => mockUseSession() }));
jest.mock("../../src/hooks/useUserProfile", () => ({ useUserProfile: () => mockUseUserProfile() }));

function mockScreen(testID: string) {
    const { View } = require("react-native");
    return () => <View testID={testID} />;
}

jest.mock("../../src/screens/AuthScreen", () => mockScreen("auth-screen"));
jest.mock("../../src/screens/DeviceUnsupportedScreen", () => mockScreen("device-unsupported-screen"));
jest.mock("../../src/screens/AddressScreen", () => mockScreen("address-screen"));
jest.mock("../../src/screens/FeedScreen", () => mockScreen("feed-screen"));
jest.mock("../../src/screens/BillOfTheMonthScreen", () => mockScreen("bill-of-the-month-screen"));
jest.mock("../../src/screens/BillDetailScreen", () => mockScreen("bill-detail-screen"));
jest.mock("../../src/screens/BillsListScreen", () => mockScreen("bills-list-screen"));
jest.mock("../../src/screens/LegislatorsListScreen", () => mockScreen("legislators-list-screen"));
jest.mock("../../src/screens/LegislatorDetailScreen", () => mockScreen("legislator-detail-screen"));
jest.mock("../../src/screens/OrgsListScreen", () => mockScreen("orgs-list-screen"));
jest.mock("../../src/screens/OrgDetailScreen", () => mockScreen("org-detail-screen"));
jest.mock("../../src/screens/ProfileScreen", () => mockScreen("profile-screen"));
jest.mock("../../src/screens/NotificationPrefsScreen", () => mockScreen("notification-prefs-screen"));
jest.mock("../../src/screens/PasskeyManagementScreen", () => mockScreen("passkey-management-screen"));
jest.mock("../../src/screens/DeleteAccountScreen", () => mockScreen("delete-account-screen"));
jest.mock("../../src/screens/MembershipsListScreen", () => mockScreen("memberships-list-screen"));
jest.mock("../../src/screens/MembershipDetailScreen", () => mockScreen("membership-detail-screen"));

import { apiClient } from "../../src/api/client";
import { authEvents } from "../../src/auth/authEvents";
import RootNavigator from "../../src/navigation/RootNavigator";
import { linking } from "../../src/navigation/linking";
import type { RootParamList } from "../../src/navigation/types";
import { inviteAttribution } from "../../src/state/inviteAttribution";

const BILL_LINK = "https://sway.vote/bills/12";

// @lat: [[mobile-auth-and-onboarding-flow#RootNavigator#A link that arrives before the main screens is kept]]
describe("a link received before the main screens", () => {
    const urlListeners = new Set<(event: { url: string }) => void>();
    const navRef = createNavigationContainerRef<RootParamList>();

    const app = () => (
        <NavigationContainer ref={navRef} linking={linking}>
            <RootNavigator />
        </NavigationContainer>
    );

    const signedOut = () => {
        mockUseSession.mockReturnValue({ isAuthenticated: false, loading: false });
        mockUseUserProfile.mockReturnValue({ user: null, loading: false });
    };

    const signedIn = (isRegistrationComplete: boolean) => {
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({
            user: { id: 1, is_registration_complete: isRegistrationComplete },
            loading: false,
        });
    };

    const signOut = () => {
        signedOut();
        act(() => authEvents.emit("signed_out"));
    };

    const sessionExpires = () => {
        signedOut();
        act(() => authEvents.emit("unauthenticated", "session_expired"));
    };

    const sessionLoading = () => {
        mockUseSession.mockReturnValue({ isAuthenticated: false, loading: true });
        mockUseUserProfile.mockReturnValue({ user: null, loading: false });
    };

    const profileLoading = () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({ user: null, loading: true });
    };

    // @lat: [[mobile-test-infrastructure-notes#Waiting for navigation before dispatch]]
    const dispatchWhenReady = async (dispatch: () => void): Promise<void> => {
        await waitFor(() => expect(navRef.isReady()).toBe(true));
        act(dispatch);
    };

    const receiveLink = (url: string) => dispatchWhenReady(() => urlListeners.forEach((listener) => listener({ url })));

    type NavState = { routes: { name: string; state?: NavState }[] };
    const countRoutes = (state: NavState | undefined, name: string): number =>
        (state?.routes ?? []).reduce(
            (count, route) => count + (route.name === name ? 1 : 0) + countRoutes(route.state, name),
            0,
        );

    const expectBillDetail = () =>
        waitFor(() =>
            expect(navRef.current?.getCurrentRoute()).toEqual(
                expect.objectContaining({ name: "BillDetail", params: { id: 12 } }),
            ),
        );

    beforeEach(() => {
        (apiClient.get as jest.Mock).mockResolvedValue({ organization: { name: "Neighborhood Association" } });
        urlListeners.clear();
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(null);
        jest.spyOn(Linking, "addEventListener").mockImplementation(((_event: string, listener: never) => {
            urlListeners.add(listener);
            return { remove: () => urlListeners.delete(listener) };
        }) as never);
        signedOut();
    });

    afterEach(() => {
        jest.restoreAllMocks();
    });

    it("opens the link that launched the app once the person has signed in", async () => {
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(BILL_LINK);
        const { rerender } = render(app());
        await screen.findByTestId("auth-screen");

        signedIn(true);
        rerender(app());

        await expectBillDetail();
    });

    it.each([
        ["https://sway.vote/users/address/edit", "Address"],
        ["https://app.sway.vote/users/passkeys", "PasskeyManagement"],
    ])("opens %s after sign-in and goes back to Profile", async (url, destination) => {
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(url);
        const { rerender } = render(app());
        await screen.findByTestId("auth-screen");

        signedIn(true);
        rerender(app());
        await waitFor(() => expect(navRef.current?.getCurrentRoute()?.name).toBe(destination));

        await dispatchWhenReady(() => navRef.goBack());
        await waitFor(() => expect(navRef.current?.getCurrentRoute()?.name).toBe("ProfileHub"));
    });

    it.each([
        ["https://sway.vote/organizations/5/memberships/12", "MembershipDetail"],
        [
            "https://app.sway.vote/organizations/5/membership_invites/signed-token/confirm_accept",
            "MembershipInviteConfirm",
        ],
    ])("lets the native back button for %s use the preceding Profile title", async (url, destination) => {
        signedIn(true);
        render(app());
        await screen.findByTestId("feed-screen");

        await receiveLink(url);
        await waitFor(() => expect(navRef.current?.getCurrentRoute()?.name).toBe(destination));
        expect(navRef.current?.getCurrentOptions()).toMatchObject({ headerBackTitle: undefined });

        await dispatchWhenReady(() => navRef.goBack());
        await waitFor(() => expect(navRef.current?.getCurrentOptions()).toMatchObject({ title: "Profile" }));
    });

    it.each([
        { destination: { screen: "ProfileHub" }, title: "Profile" },
        { destination: { screen: "Address" }, title: "Address" },
        { destination: { screen: "NotificationPrefs" }, title: "Notification Preferences" },
        { destination: { screen: "PasskeyManagement" }, title: "Passkey Management" },
        { destination: { screen: "DeleteAccount" }, title: "Delete Account" },
        { destination: { screen: "MembershipsList" }, title: "Memberships" },
        {
            destination: { screen: "MembershipDetail", params: { orgId: 5, id: 12 } },
            title: "Membership",
        },
        {
            destination: { screen: "MembershipInviteConfirm", params: { orgId: 5, token: "signed-token" } },
            title: "Invitation",
        },
    ] satisfies { destination: NonNullable<RootParamList["Profile"]>; title: string }[])(
        "provides $title as the native title for $destination.screen",
        async ({ destination, title }) => {
            signedIn(true);
            render(app());
            await screen.findByTestId("feed-screen");

            await dispatchWhenReady(() => navRef.navigate("Profile", destination));
            await waitFor(() => expect(navRef.current?.getCurrentOptions()).toMatchObject({ title }));
        },
    );

    it("lets a memberships link use the preceding Address title", async () => {
        signedIn(true);
        render(app());
        await screen.findByTestId("feed-screen");

        await receiveLink("https://sway.vote/users/address/edit");
        await screen.findByTestId("address-screen");

        await receiveLink("https://sway.vote/users/organization_memberships");
        await screen.findByTestId("memberships-list-screen");
        expect(navRef.current?.getCurrentOptions()).toMatchObject({ headerBackTitle: undefined });

        await dispatchWhenReady(() => navRef.goBack());
        await waitFor(() => expect(navRef.current?.getCurrentOptions()).toMatchObject({ title: "Address" }));
    });

    it("lets the native back button for membership detail use the preceding Memberships title", async () => {
        signedIn(true);
        render(app());
        await screen.findByTestId("feed-screen");

        await dispatchWhenReady(() => navRef.navigate("Profile", { screen: "MembershipsList", initial: false }));
        await screen.findByTestId("memberships-list-screen");

        await dispatchWhenReady(() =>
            navRef.navigate("Profile", { screen: "MembershipDetail", params: { orgId: 5, id: 12 } }),
        );
        await screen.findByTestId("membership-detail-screen");
        expect(navRef.current?.getCurrentOptions()).toMatchObject({ headerBackTitle: undefined });

        await dispatchWhenReady(() => navRef.goBack());
        await waitFor(() => expect(navRef.current?.getCurrentOptions()).toMatchObject({ title: "Memberships" }));
    });

    it.each([
        ["https://sway.vote/users/address/edit", "Address"],
        ["https://app.sway.vote/users/passkeys", "PasskeyManagement"],
    ])("keeps %s open when accepting an invitation behind it", async (url, destination) => {
        const pendingAccept = Promise.withResolvers<unknown>();
        (apiClient.post as jest.Mock).mockReturnValueOnce(pendingAccept.promise);
        signedIn(true);
        render(app());
        await screen.findByTestId("feed-screen");

        await receiveLink("https://sway.vote/organizations/5/membership_invites/signed-token/confirm_accept");
        const acceptButton = await screen.findByTestId("invite-confirm-accept");
        expect(navRef.current?.getCurrentOptions()).toMatchObject({ title: "Invitation" });
        await act(async () => fireEvent.press(acceptButton));
        expect(apiClient.post).toHaveBeenLastCalledWith(
            "/organizations/5/membership_invites/signed-token/accept",
            undefined,
        );

        await receiveLink(url);
        await waitFor(() => expect(navRef.current?.getCurrentRoute()?.name).toBe(destination));

        await act(async () => pendingAccept.resolve({ ok: true }));
        expect(navRef.current?.getCurrentRoute()?.name).toBe(destination);
        expect(navRef.current?.getCurrentOptions()).toMatchObject({ headerBackTitle: undefined });

        await dispatchWhenReady(() => navRef.goBack());
        await waitFor(() => expect(navRef.current?.getCurrentRoute()?.name).toBe("MembershipsList"));
        expect(navRef.current?.getCurrentOptions()).toMatchObject({ title: "Memberships" });
    });

    it("keeps a newer bill link open while a share resolves underneath it", async () => {
        const shareUuid = "550e8400-e29b-41d4-a716-446655440000";
        const pendingShare = Promise.withResolvers<{ bill_id: number }>();
        (apiClient.get as jest.Mock).mockReturnValueOnce(pendingShare.promise);
        signedIn(true);
        render(app());
        await screen.findByTestId("feed-screen");

        await receiveLink(`https://app.sway.vote/bill_shares/${shareUuid}`);
        await screen.findByTestId("bill-share-loading");
        expect(apiClient.get).toHaveBeenLastCalledWith(`/bill_shares/${shareUuid}`);

        await receiveLink(BILL_LINK);
        await expectBillDetail();
        await act(async () => pendingShare.resolve({ bill_id: 42 }));

        expect(navRef.current?.getCurrentRoute()).toMatchObject({ name: "BillDetail", params: { id: 12 } });

        await dispatchWhenReady(() => navRef.goBack());
        await waitFor(() =>
            expect(navRef.current?.getCurrentRoute()).toMatchObject({ name: "BillDetail", params: { id: 42 } }),
        );
    });

    it("opens the link that launched the app after the session loads and the person signs in", async () => {
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(BILL_LINK);
        sessionLoading();
        const { rerender } = render(app());
        await screen.findByTestId("root-navigator-loading");

        signedOut();
        rerender(app());
        await screen.findByTestId("auth-screen");

        signedIn(true);
        rerender(app());

        await expectBillDetail();
    });

    it("opens the link that launched the app after sign-in while the profile loads", async () => {
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(BILL_LINK);
        const { rerender } = render(app());
        await screen.findByTestId("auth-screen");

        profileLoading();
        rerender(app());
        await screen.findByTestId("root-navigator-loading");

        signedIn(true);
        rerender(app());

        await expectBillDetail();
    });

    it("opens the link that launched the app once when the person is already signed in", async () => {
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(BILL_LINK);
        sessionLoading();
        const { rerender } = render(app());
        await screen.findByTestId("root-navigator-loading");

        signedIn(true);
        rerender(app());

        await expectBillDetail();
        expect(countRoutes(navRef.current?.getRootState() as NavState, "BillDetail")).toBe(1);
    });

    it("forgets the link that launched the app when the person signs out before finishing", async () => {
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(BILL_LINK);
        signedIn(false);
        const { rerender } = render(app());
        await screen.findByTestId("address-screen");

        signOut();
        rerender(app());
        await screen.findByTestId("auth-screen");

        signedIn(true);
        rerender(app());

        await waitFor(() => expect(navRef.current?.getCurrentRoute()).toBeDefined());
        expect(navRef.current?.getCurrentRoute()?.name).not.toBe("BillDetail");
    });

    // @lat: [[mobile-auth-and-onboarding-flow#RootNavigator#An expired session keeps the kept link and invite]]
    it("opens the link that launched the app when the stored session has expired and the person signs in again", async () => {
        jest.spyOn(Linking, "getInitialURL").mockResolvedValue(BILL_LINK);
        profileLoading();
        const { rerender } = render(app());
        await screen.findByTestId("root-navigator-loading");

        sessionExpires();
        rerender(app());
        await screen.findByTestId("auth-screen");

        signedIn(true);
        rerender(app());

        await expectBillDetail();
    });

    it("opens a link received while signed out after sign-in while the profile loads", async () => {
        const { rerender } = render(app());
        await screen.findByTestId("auth-screen");
        await receiveLink(BILL_LINK);

        profileLoading();
        rerender(app());
        await screen.findByTestId("root-navigator-loading");

        signedIn(true);
        rerender(app());

        await expectBillDetail();
    });

    it("opens a link received while signed out once the person has signed in", async () => {
        const { rerender } = render(app());
        await screen.findByTestId("auth-screen");
        await receiveLink(BILL_LINK);

        signedIn(true);
        rerender(app());

        await expectBillDetail();
    });

    it("opens a link received during onboarding once registration is complete", async () => {
        signedIn(false);
        const { rerender } = render(app());
        await screen.findByTestId("address-screen");
        await receiveLink(BILL_LINK);

        signedIn(true);
        rerender(app());

        await expectBillDetail();
    });

    it("opens a link at once when the main screens are already showing", async () => {
        signedIn(true);
        render(app());
        await waitFor(() => expect(navRef.current?.getCurrentRoute()).toBeDefined());

        await receiveLink(BILL_LINK);

        await expectBillDetail();
    });

    it("discards the kept link when the person signs out before finishing", async () => {
        signedIn(false);
        const { rerender } = render(app());
        await screen.findByTestId("address-screen");
        await receiveLink(BILL_LINK);

        signOut();
        rerender(app());
        await screen.findByTestId("auth-screen");

        signedIn(true);
        rerender(app());

        await waitFor(() => expect(navRef.current?.getCurrentRoute()).toBeDefined());
        expect(navRef.current?.getCurrentRoute()?.name).not.toBe("BillDetail");
    });

    // @lat: [[well-known-controller-notes#Mobile: linking.ts#Invite links store a key and open no screen]]
    it("does not keep an invite link, so its key is not stored again after registration used it", async () => {
        const { rerender } = render(app());
        await screen.findByTestId("auth-screen");
        await receiveLink("https://sway.vote/s/abc123");
        expect(inviteAttribution.get()).toBe("s:abc123");
        inviteAttribution.clear();

        signedIn(true);
        rerender(app());

        await waitFor(() => expect(navRef.current?.getCurrentRoute()).toBeDefined());
        expect(inviteAttribution.get()).toBeNull();
    });

    // @lat: [[mobile-auth-and-onboarding-flow#RootNavigator#Signing out forgets the stored invite]]
    describe("the stored invite key", () => {
        afterEach(() => {
            inviteAttribution.clear();
        });

        it("is forgotten when the person signs out, so the next person to register is not credited to that inviter", async () => {
            signedIn(true);
            const { rerender } = render(app());
            await waitFor(() => expect(navRef.current?.getCurrentRoute()).toBeDefined());
            await receiveLink("https://sway.vote/s/abc123");
            expect(inviteAttribution.get()).toBe("s:abc123");

            signOut();
            rerender(app());
            await screen.findByTestId("auth-screen");

            expect(inviteAttribution.get()).toBeNull();
        });

        // @lat: [[mobile-auth-and-onboarding-flow#RootNavigator#An expired session keeps the kept link and invite]]
        it("survives an expired stored session until the person signs in and registers", async () => {
            jest.spyOn(Linking, "getInitialURL").mockResolvedValue("https://sway.vote/s/abc123");
            signedIn(false);
            const { rerender } = render(app());
            await screen.findByTestId("address-screen");
            expect(inviteAttribution.get()).toBe("s:abc123");

            sessionExpires();
            rerender(app());
            await screen.findByTestId("auth-screen");

            signedIn(false);
            rerender(app());
            await screen.findByTestId("address-screen");

            expect(inviteAttribution.get()).toBe("s:abc123");
        });

        it("is stored from the link that launched the app while signed out", async () => {
            jest.spyOn(Linking, "getInitialURL").mockResolvedValue("https://sway.vote/s/abc123");

            render(app());
            await screen.findByTestId("auth-screen");

            expect(inviteAttribution.get()).toBe("s:abc123");
        });

        it("is kept when the app starts signed out, so a launch invite link still credits its inviter", async () => {
            inviteAttribution.set("s:abc123");

            render(app());
            await screen.findByTestId("auth-screen");

            expect(inviteAttribution.get()).toBe("s:abc123");
        });
    });
});
