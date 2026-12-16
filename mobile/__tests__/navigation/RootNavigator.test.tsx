import React from "react";
import { fireEvent, render, screen, waitFor, within } from "@testing-library/react-native";

import { ApiRequestError } from "../../src/api/errors";

const mockUseSession = jest.fn();
const mockUseUserProfile = jest.fn();
const mockAppDrawerUnmount = jest.fn();
const mockSubmitVote = jest.fn();

jest.mock("../../src/hooks/useSession", () => ({ useSession: () => mockUseSession() }));
jest.mock("../../src/hooks/useUserProfile", () => ({ useUserProfile: () => mockUseUserProfile() }));
jest.mock("../../src/hooks/useCastUserVote", () => ({
    useCastUserVote: () => ({ submit: mockSubmitVote, isOnline: true }),
}));
jest.mock("../../src/navigation/AppDrawer", () => {
    const { useEffect } = require("react");
    const { View } = require("react-native");
    return () => {
        useEffect(() => mockAppDrawerUnmount, []);
        return <View testID="app-drawer" />;
    };
});
jest.mock("../../src/navigation/AuthStack", () => {
    const { Pressable } = require("react-native");
    return ({
        onContinueWithPreviewVote,
    }: React.ComponentProps<typeof import("../../src/navigation/AuthStack").default>) => (
        <Pressable
            testID="auth-stack"
            onPress={() => onContinueWithPreviewVote?.({ billId: 17, title: "Housing bill", support: "against" })}
        />
    );
});
jest.mock("../../src/navigation/OnboardingStack", () => {
    const { View } = require("react-native");
    return () => <View testID="onboarding-stack" />;
});

import RootNavigator from "../../src/navigation/RootNavigator";

describe("RootNavigator preview vote", () => {
    const beginPreviewSignup = () => {
        mockUseSession.mockReturnValue({ isAuthenticated: false, loading: false });
        mockUseUserProfile.mockReturnValue({ user: null, loading: false });
        const { rerender } = render(<RootNavigator />);

        fireEvent.press(screen.getByTestId("auth-stack"));
        expect(mockSubmitVote).not.toHaveBeenCalled();

        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({ user: { id: 1, is_registration_complete: false }, loading: false });
        rerender(<RootNavigator />);
        expect(screen.getByTestId("onboarding-stack")).toBeTruthy();
        expect(mockSubmitVote).not.toHaveBeenCalled();

        mockUseUserProfile.mockReturnValue({ user: { id: 1, is_registration_complete: true }, loading: false });
        rerender(<RootNavigator />);
    };

    beforeEach(() => {
        mockSubmitVote.mockReset();
    });

    it("preserves the choice through onboarding and submits only if the registered reader confirms", async () => {
        mockSubmitVote.mockResolvedValue({});
        beginPreviewSignup();

        expect(screen.getByText("Against")).toBeTruthy();
        expect(screen.getByText("Housing bill")).toBeTruthy();
        expect(mockSubmitVote).not.toHaveBeenCalled();
        fireEvent.press(screen.getByRole("button", { name: "Submit vote" }));

        await waitFor(() => expect(screen.getByTestId("app-drawer")).toBeTruthy());
        expect(mockSubmitVote).toHaveBeenCalledTimes(1);
        expect(mockSubmitVote).toHaveBeenCalledWith(17, "against");
    });

    it("keeps a previously recorded vote and lets the reader continue", async () => {
        mockSubmitVote.mockRejectedValue(
            new ApiRequestError("vote_already_recorded", "Your vote is already recorded."),
        );
        beginPreviewSignup();

        fireEvent.press(screen.getByRole("button", { name: "Submit vote" }));
        expect(await screen.findByText("Your vote is already recorded.")).toBeTruthy();
        expect(screen.queryByRole("button", { name: "Submit vote" })).toBeNull();
        fireEvent.press(screen.getByRole("button", { name: "Continue to Sway" }));
        expect(screen.getByTestId("app-drawer")).toBeTruthy();
        expect(mockSubmitVote).toHaveBeenCalledTimes(1);
    });

    it("retries the same choice when submission fails temporarily", async () => {
        mockSubmitVote.mockRejectedValueOnce(new Error("connection lost")).mockResolvedValue({});
        beginPreviewSignup();

        fireEvent.press(screen.getByRole("button", { name: "Submit vote" }));
        expect(await screen.findByText("Your vote could not be submitted. Try again.")).toBeTruthy();
        fireEvent.press(screen.getByRole("button", { name: "Submit vote" }));

        await waitFor(() => expect(screen.getByTestId("app-drawer")).toBeTruthy());
        expect(mockSubmitVote.mock.calls).toEqual([
            [17, "against"],
            [17, "against"],
        ]);
    });

    it("allows skipping without submitting a vote", () => {
        beginPreviewSignup();

        fireEvent.press(screen.getByRole("button", { name: "Skip" }));
        expect(screen.getByTestId("app-drawer")).toBeTruthy();
        expect(mockSubmitVote).not.toHaveBeenCalled();
    });
});

describe("RootNavigator registration gate", () => {
    beforeEach(() => {
        jest.clearAllMocks();
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({
            user: {
                id: 1,
                address: { street: "100 N Holliday St", city: "Baltimore", region_code: "MD" },
                is_registration_complete: false,
            },
            loading: false,
        });
    });

    // @lat: [[identity-and-access#Registration is asynchronous by necessity]]
    it("keeps a saved address in onboarding until the derived completion field is true", () => {
        render(<RootNavigator />);

        expect(screen.getByTestId("onboarding-stack")).toBeTruthy();
        expect(screen.queryByTestId("app-drawer")).toBeNull();
    });

    it("enters the app drawer when the derived completion field is true", () => {
        mockUseUserProfile.mockReturnValue({
            user: {
                id: 1,
                is_registration_complete: true,
            },
            loading: false,
        });

        render(<RootNavigator />);

        expect(screen.getByTestId("app-drawer")).toBeTruthy();
    });

    it("keeps a missing completion field in onboarding even when the address exists", () => {
        mockUseUserProfile.mockReturnValue({
            user: { id: 1, address: { street: "100 N Holliday St" } },
            loading: false,
        });

        render(<RootNavigator />);

        expect(screen.getByTestId("onboarding-stack")).toBeTruthy();
    });
});

describe("RootNavigator loading state", () => {
    beforeEach(() => {
        jest.clearAllMocks();
        mockUseUserProfile.mockReturnValue({ user: null, loading: false });
    });

    it("shows the Sway logo and a loading indicator while the session loads", () => {
        mockUseSession.mockReturnValue({ isAuthenticated: false, loading: true });

        render(<RootNavigator />);

        const loading = screen.getByTestId("root-navigator-loading");
        expect(within(loading).getByLabelText("Sway").type).toBe("Image");
        expect(within(loading).getByLabelText("Loading")).toBeTruthy();
    });

    it("keeps the app mounted while a signed-in user's profile refetches", () => {
        const user = { id: 1, is_registration_complete: true };
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({ user, loading: false });
        const { rerender } = render(<RootNavigator />);

        mockUseUserProfile.mockReturnValue({ user, loading: true });
        rerender(<RootNavigator />);

        expect(screen.queryByTestId("root-navigator-loading")).toBeNull();
        expect(screen.getByTestId("app-drawer")).toBeTruthy();
        expect(mockAppDrawerUnmount).not.toHaveBeenCalled();
    });

    it("shows the loading screen while a signed-in session loads its first profile", () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({ user: null, loading: true });

        render(<RootNavigator />);

        expect(screen.getByTestId("root-navigator-loading")).toBeTruthy();
    });

    // @lat: [[mobile-auth-and-onboarding-flow#RootNavigator]]
    it("offers a retry instead of onboarding when a signed-in profile load finishes with no user", () => {
        const refresh = jest.fn();
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({ user: null, loading: false, refresh });

        render(<RootNavigator />);

        expect(screen.getByTestId("root-navigator-load-failed")).toBeTruthy();
        expect(screen.getByText("We could not load your account")).toBeTruthy();
        expect(screen.queryByTestId("onboarding-stack")).toBeNull();
        expect(screen.queryByTestId("root-navigator-loading")).toBeNull();

        fireEvent.press(screen.getByTestId("root-navigator-load-failed-cta"));

        expect(refresh).toHaveBeenCalledTimes(1);
    });

    it("swaps the retry screen for the loading screen while the retry runs", () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({ user: null, loading: false, refresh: jest.fn() });
        const { rerender } = render(<RootNavigator />);

        mockUseUserProfile.mockReturnValue({ user: null, loading: true, refresh: jest.fn() });
        rerender(<RootNavigator />);

        expect(screen.queryByTestId("root-navigator-load-failed")).toBeNull();
        expect(screen.getByTestId("root-navigator-loading")).toBeTruthy();
    });

    it("lands on the app drawer when the retry loads a registered user", () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true, loading: false });
        mockUseUserProfile.mockReturnValue({ user: null, loading: false, refresh: jest.fn() });
        const { rerender } = render(<RootNavigator />);

        mockUseUserProfile.mockReturnValue({
            user: { id: 1, is_registration_complete: true },
            loading: false,
            refresh: jest.fn(),
        });
        rerender(<RootNavigator />);

        expect(screen.queryByTestId("root-navigator-load-failed")).toBeNull();
        expect(screen.getByTestId("app-drawer")).toBeTruthy();
    });

    it("shows the sign-in stack, not the retry screen, when signed out", () => {
        mockUseSession.mockReturnValue({ isAuthenticated: false, loading: false });

        render(<RootNavigator />);

        expect(screen.getByTestId("auth-stack")).toBeTruthy();
        expect(screen.queryByTestId("root-navigator-load-failed")).toBeNull();
    });
});
