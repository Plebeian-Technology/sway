const mockDispatch = jest.fn();
const mockNavigation = { dispatch: mockDispatch, getState: () => ({ key: "profile-stack" }) };

jest.mock("../../src/api/client", () => ({ apiClient: { get: jest.fn(), post: jest.fn() } }));

jest.mock("@react-navigation/native", () => ({
    ...jest.requireActual("@react-navigation/native"),
    useNavigation: () => mockNavigation,
}));

jest.mock("expo-haptics", () => ({
    impactAsync: jest.fn(async () => {}),
    ImpactFeedbackStyle: { Light: "Light" },
}));

jest.mock("../../src/components/SkeletonCard", () => {
    const { View } = require("react-native");
    return { SkeletonCard: () => <View testID="skeleton-card" /> };
});

import React from "react";
import { StackActions } from "@react-navigation/native";
import { act, fireEvent, render, screen } from "@testing-library/react-native";

import MembershipInviteConfirmScreen from "../../src/screens/MembershipInviteConfirmScreen";
import { apiClient } from "../../src/api/client";
import { ApiRequestError } from "../../src/api/errors";
import { ThemeProvider } from "../../src/theme/ThemeProvider";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";

const mockGet = apiClient.get as jest.Mock;
const mockPost = apiClient.post as jest.Mock;

const membershipsReplacement = {
    ...StackActions.replace("MembershipsList"),
    source: "invite-confirm",
    target: "profile-stack",
};

const TOKEN = "signed token/with=chars";
const ENCODED_TOKEN = encodeURIComponent(TOKEN);
const confirmation = {
    signed_token: TOKEN,
    organization: { id: 5, name: "Baltimore Bike Coalition" },
    inviter_name: "Ada Admin",
    expires_at: "2026-12-01T00:00:00Z",
};

type LinkParams = { orgId?: number; token?: string };

const screenFor = (params: LinkParams) => (
    <ThemeProvider initialMode="light">
        <MembershipInviteConfirmScreen route={{ key: "invite-confirm", params }} />
    </ThemeProvider>
);

const open = (params: LinkParams = { orgId: 5, token: TOKEN }) => render(screenFor(params));

const pressAccept = () =>
    act(async () => {
        fireEvent.press(screen.getByTestId("invite-confirm-accept"));
    });

// @lat: [[membership-invite-accept-flow#Mobile: MembershipInviteConfirmScreen, the confirm step for an emailed link]]
describe("MembershipInviteConfirmScreen", () => {
    beforeEach(() => {
        mockGet.mockReset();
        mockPost.mockReset();
        mockDispatch.mockReset();
    });

    it("shows the organization, the inviter and the accept button", async () => {
        mockGet.mockResolvedValue(confirmation);

        open();

        expect(await screen.findByText("Accept invitation to Baltimore Bike Coalition")).toBeTruthy();
        expect(screen.getByText("Invited by Ada Admin")).toBeTruthy();
        expect(screen.getByText(PARITY_COPY.memberships.acceptLabel)).toBeTruthy();
        expect(mockGet).toHaveBeenCalledWith(`/organizations/5/membership_invites/${ENCODED_TOKEN}/confirm_accept`);
    });

    it("accepts with the encoded token and lands on the memberships list", async () => {
        mockGet.mockResolvedValue(confirmation);
        mockPost.mockResolvedValue({ ok: true });
        open();
        await screen.findByTestId("invite-confirm-accept");

        await pressAccept();

        expect(mockPost).toHaveBeenCalledWith(`/organizations/5/membership_invites/${ENCODED_TOKEN}/accept`, undefined);
        expect(mockDispatch).toHaveBeenCalledWith(membershipsReplacement);
    });

    it("shows the server's message when the invitation cannot be confirmed", async () => {
        mockGet.mockRejectedValue(new ApiRequestError("http_410", "Invitation expired.", undefined, 410));

        open();

        expect(await screen.findByText("Invitation expired.")).toBeTruthy();
        expect(screen.queryByTestId("invite-confirm-accept")).toBeNull();
    });

    it("shows the new invitation when a second link opens the screen already showing an error", async () => {
        mockGet.mockRejectedValueOnce(new ApiRequestError("http_410", "Invitation expired.", undefined, 410));
        mockGet.mockResolvedValueOnce(confirmation);
        const { rerender } = open({ orgId: 5, token: "expired" });
        await screen.findByText("Invitation expired.");

        rerender(screenFor({ orgId: 5, token: TOKEN }));

        expect(await screen.findByText("Accept invitation to Baltimore Bike Coalition")).toBeTruthy();
        expect(screen.queryByText("Invitation expired.")).toBeNull();
    });

    it("shows the new invitation when a second link opens the screen after an unusable link", async () => {
        mockGet.mockResolvedValue(confirmation);
        const { rerender } = open({ orgId: 5 });
        expect(screen.getByText("Invitation not found.")).toBeTruthy();

        rerender(screenFor({ orgId: 5, token: TOKEN }));

        expect(await screen.findByText("Accept invitation to Baltimore Bike Coalition")).toBeTruthy();
    });

    it("shows 'Invitation not found.' when an unusable link replaces a loaded invitation", async () => {
        mockGet.mockResolvedValue(confirmation);
        const { rerender } = open();
        await screen.findByTestId("invite-confirm-accept");

        rerender(screenFor({ orgId: 5 }));

        expect(screen.getByText("Invitation not found.")).toBeTruthy();
        expect(screen.queryByTestId("invite-confirm-accept")).toBeNull();
    });

    it("clears the accept error when a second link opens the screen", async () => {
        mockGet.mockResolvedValue(confirmation);
        mockPost.mockRejectedValueOnce(
            new ApiRequestError("http_422", "This invitation is no longer valid.", undefined, 422),
        );
        const { rerender } = open({ orgId: 5, token: "first" });
        await screen.findByTestId("invite-confirm-accept");
        await pressAccept();
        expect(screen.getByText("This invitation is no longer valid.")).toBeTruthy();

        rerender(screenFor({ orgId: 5, token: TOKEN }));

        await screen.findByTestId("invite-confirm-accept");
        expect(screen.queryByText("This invitation is no longer valid.")).toBeNull();
    });

    it.each(["success", "failure"])(
        "ignores an old accept %s while the new invitation is accepting",
        async (result) => {
            const firstAccept = Promise.withResolvers<unknown>();
            const nextAccept = Promise.withResolvers<unknown>();
            const nextConfirmation = { ...confirmation, inviter_name: "Second Inviter" };
            mockGet.mockResolvedValueOnce(confirmation).mockResolvedValueOnce(nextConfirmation);
            mockPost.mockReturnValueOnce(firstAccept.promise).mockReturnValueOnce(nextAccept.promise);

            const { rerender } = open();
            await screen.findByTestId("invite-confirm-accept");
            await pressAccept();

            rerender(screenFor({ orgId: 5, token: "second-token" }));
            await screen.findByText("Invited by Second Inviter");
            await pressAccept();

            await act(async () => {
                if (result === "success") firstAccept.resolve({ ok: true });
                else firstAccept.reject(new Error("First invitation expired."));
            });

            expect(mockDispatch).not.toHaveBeenCalled();
            expect(screen.queryByText("First invitation expired.")).toBeNull();
            expect(screen.getByTestId("invite-confirm-accept")).toBeDisabled();
            expect(mockPost).toHaveBeenNthCalledWith(
                2,
                "/organizations/5/membership_invites/second-token/accept",
                undefined,
            );

            await act(async () => {
                nextAccept.resolve({ ok: true });
            });

            expect(mockDispatch).toHaveBeenCalledTimes(1);
            expect(mockDispatch).toHaveBeenCalledWith(membershipsReplacement);
        },
    );

    it("ignores a successful accept after the confirmation screen unmounts", async () => {
        const pendingAccept = Promise.withResolvers<unknown>();
        mockGet.mockResolvedValue(confirmation);
        mockPost.mockReturnValue(pendingAccept.promise);

        const { unmount } = open();
        await screen.findByTestId("invite-confirm-accept");
        await pressAccept();
        unmount();

        await act(async () => {
            pendingAccept.resolve({ ok: true });
        });

        expect(mockDispatch).not.toHaveBeenCalled();
    });

    it("shows the server's message and keeps the button usable when accepting fails", async () => {
        mockGet.mockResolvedValue(confirmation);
        mockPost.mockRejectedValueOnce(
            new ApiRequestError("http_422", "This invitation is no longer valid.", undefined, 422),
        );
        mockPost.mockResolvedValueOnce({ ok: true });
        open();
        await screen.findByTestId("invite-confirm-accept");

        await pressAccept();

        expect(screen.getByText("This invitation is no longer valid.")).toBeTruthy();
        expect(mockDispatch).not.toHaveBeenCalled();

        await pressAccept();

        expect(mockDispatch).toHaveBeenCalledWith(membershipsReplacement);
    });

    it.each([{ orgId: Number.NaN, token: TOKEN }, { orgId: 5 }, {}])(
        "shows 'Invitation not found.' without calling the server for the link values %p",
        (params) => {
            open(params);

            expect(screen.getByText("Invitation not found.")).toBeTruthy();
            expect(mockGet).not.toHaveBeenCalled();
        },
    );
});
