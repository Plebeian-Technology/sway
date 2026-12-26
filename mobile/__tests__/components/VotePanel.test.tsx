import React from "react";
import { act, fireEvent, render, screen } from "@testing-library/react-native";

import { VotePanel } from "../../src/components/VotePanel";
import { ApiRequestError } from "../../src/api/errors";
import { ThemeProvider } from "../../src/theme/ThemeProvider";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";

const mockNotificationAsync = jest.fn(async (..._args: unknown[]) => {});
jest.mock("expo-haptics", () => ({
    impactAsync: jest.fn(async () => {}),
    notificationAsync: (...args: unknown[]) => mockNotificationAsync(...args),
    ImpactFeedbackStyle: { Light: "Light", Medium: "Medium", Heavy: "Heavy" },
    NotificationFeedbackType: { Success: "Success", Warning: "Warning", Error: "Error" },
}));

jest.mock("../../src/hooks/useSession", () => ({
    useSession: () => ({ isAuthenticated: true, loading: false, signOut: jest.fn(), signOutAll: jest.fn() }),
}));

let mockIsOnline = true;
const mockSubmit = jest.fn();
jest.mock("../../src/hooks/useCastUserVote", () => ({
    useCastUserVote: () => ({ submit: mockSubmit, isOnline: mockIsOnline, pending: false }),
}));

type TestProps = Omit<React.ComponentProps<typeof VotePanel>, "onVoted"> & {
    onVoted?: React.ComponentProps<typeof VotePanel>["onVoted"];
};

const wrap = ({ onVoted = jest.fn(), ...props }: TestProps) =>
    render(
        <ThemeProvider initialMode="light">
            <VotePanel {...props} onVoted={onVoted} />
        </ThemeProvider>,
    );

describe("VotePanel disabled-state caption", () => {
    beforeEach(() => {
        mockIsOnline = true;
        mockSubmit.mockReset();
    });

    test("shows no caption while voting is open", () => {
        wrap({ bill: { id: 1, title: "HB 1" }, userVote: null });
        expect(screen.queryByTestId("vote-panel-caption")).toBeNull();
    });

    test("says why the buttons are dim when the device is offline", () => {
        mockIsOnline = false;
        wrap({ bill: { id: 1, title: "HB 1" }, userVote: null });
        const caption = screen.getByTestId("vote-panel-caption");
        expect(caption.props.children).toBe(PARITY_COPY.vote.offlineMessage);
        expect(caption.props.className).toContain("text-sm");
        expect(caption.props.className).toContain("text-muted-foreground-light");
    });

    test("says why the buttons are dim when the bill is archived", () => {
        wrap({ bill: { id: 1, title: "HB 1", active: false }, userVote: null });
        expect(screen.getByTestId("vote-panel-caption").props.children).toBe(PARITY_COPY.votePanel.archivedBill);
    });

    // @lat: [[user-vote-submission#Disabled mobile vote hints]]
    test.each([
        ["a past", "2020-01-01T00:00:00Z"],
        ["a future", "2030-01-01T00:00:00Z"],
    ])("closes voting on an inactive bill with %s release date", (_when, scheduled_release_date_utc) => {
        wrap({
            bill: { id: 1, title: "HB 1", active: false, scheduled_release_date_utc },
            userVote: null,
        });
        expect(screen.getByTestId("vote-panel-for").props.accessibilityState).toEqual(
            expect.objectContaining({ disabled: true }),
        );
        expect(screen.getByTestId("vote-panel-against").props.accessibilityState).toEqual(
            expect.objectContaining({ disabled: true }),
        );
        expect(screen.getByTestId("vote-panel-caption").props.children).toBe(PARITY_COPY.votePanel.archivedBill);
    });

    test.each([
        ["for", "FOR"],
        ["against", "AGAINST"],
    ] as const)("records a %s vote in words once it is cast", (support, upper) => {
        wrap({ bill: { id: 1, title: "HB 1" }, userVote: support });
        expect(screen.getByTestId("vote-panel-caption").props.children).toBe(PARITY_COPY.votePanel.recordedVote(upper));
    });

    test("prefers the recorded vote over the offline and archived reasons", () => {
        mockIsOnline = false;
        wrap({ bill: { id: 1, title: "HB 1", active: false }, userVote: "for" });
        expect(screen.getByTestId("vote-panel-caption").props.children).toBe(PARITY_COPY.votePanel.recordedVote("FOR"));
    });

    test("prefers the archived reason over the offline one", () => {
        mockIsOnline = false;
        wrap({ bill: { id: 1, title: "HB 1", active: false }, userVote: null });
        expect(screen.getByTestId("vote-panel-caption").props.children).toBe(PARITY_COPY.votePanel.archivedBill);
    });
});

describe("VotePanel submit errors", () => {
    beforeEach(() => {
        mockIsOnline = true;
        mockSubmit.mockReset();
    });

    const castFor = async () => {
        await act(async () => {
            fireEvent.press(screen.getByTestId("vote-panel-for"));
        });
        await act(async () => {
            fireEvent.press(screen.getByTestId("vote-panel-confirm-submit"));
        });
    };

    test("shows the server's message when it refuses a vote on a bill that is not open", async () => {
        mockSubmit.mockRejectedValue(
            new ApiRequestError("bill_inactive", "Voting is closed for this bill.", undefined, 422),
        );
        wrap({ bill: { id: 1, title: "HB 1" }, userVote: null });

        await castFor();

        expect(screen.getByTestId("vote-panel-error").props.children).toBe("Voting is closed for this bill.");
    });

    test("keeps the retry text for a failure that a retry can fix", async () => {
        mockSubmit.mockRejectedValue(new ApiRequestError("http_500", "HTTP 500", undefined, 500));
        wrap({ bill: { id: 1, title: "HB 1" }, userVote: null });

        await castFor();

        expect(screen.getByTestId("vote-panel-error").props.children).toBe("Vote failed. Please try again.");
    });
});

describe("VotePanel saved confirmation feedback", () => {
    beforeEach(() => {
        mockIsOnline = true;
        mockSubmit.mockReset();
        mockSubmit.mockResolvedValue({});
        mockNotificationAsync.mockClear();
    });

    test.each([
        ["for", "vote-panel-for", "FOR"],
        ["against", "vote-panel-against", "AGAINST"],
    ] as const)(
        "shows a saved confirmation banner and triggers success haptic after casting %s",
        async (support, btnId, upper) => {
            const onVoted = jest.fn();
            wrap({ bill: { id: 1, title: "HB 1" }, userVote: null, onVoted });

            await act(async () => {
                fireEvent.press(screen.getByTestId(btnId));
            });
            await act(async () => {
                fireEvent.press(screen.getByTestId("vote-panel-confirm-submit"));
            });

            const confirmation = screen.getByTestId("vote-panel-confirmation");
            expect(confirmation.props.accessibilityRole).toBe("alert");
            expect(screen.getByText(PARITY_COPY.votePanel.voteSaved(upper))).toBeTruthy();
            expect(screen.queryByTestId("vote-panel-caption")).toBeNull();
            expect(mockNotificationAsync).toHaveBeenCalledWith("Success");
            expect(onVoted).toHaveBeenCalledWith(support);
        },
    );

    test("keeps the confirmation visible after bill refresh returns the saved vote, and clears it on a new bill", async () => {
        const { rerender } = wrap({ bill: { id: 1, title: "HB 1" }, userVote: null });

        await act(async () => {
            fireEvent.press(screen.getByTestId("vote-panel-for"));
        });
        await act(async () => {
            fireEvent.press(screen.getByTestId("vote-panel-confirm-submit"));
        });
        expect(screen.getByTestId("vote-panel-confirmation")).toBeTruthy();

        rerender(
            <ThemeProvider initialMode="light">
                <VotePanel bill={{ id: 1, title: "HB 1" }} userVote="for" onVoted={jest.fn()} />
            </ThemeProvider>,
        );
        expect(screen.getByTestId("vote-panel-confirmation")).toBeTruthy();

        rerender(
            <ThemeProvider initialMode="light">
                <VotePanel bill={{ id: 2, title: "HB 2" }} userVote={null} onVoted={jest.fn()} />
            </ThemeProvider>,
        );
        expect(screen.queryByTestId("vote-panel-confirmation")).toBeNull();
    });

    test("confirms the vote and calls onVoted even when success haptic throws synchronously", async () => {
        const onVoted = jest.fn();
        mockNotificationAsync.mockImplementationOnce(() => {
            throw new Error("haptics unavailable");
        });
        wrap({ bill: { id: 1, title: "HB 1" }, userVote: null, onVoted });

        await act(async () => {
            fireEvent.press(screen.getByTestId("vote-panel-for"));
        });
        await act(async () => {
            fireEvent.press(screen.getByTestId("vote-panel-confirm-submit"));
        });

        expect(screen.getByTestId("vote-panel-confirmation")).toBeTruthy();
        expect(screen.queryByTestId("vote-panel-error")).toBeNull();
        expect(onVoted).toHaveBeenCalledTimes(1);
    });
});
