import React from "react";
import { act, render, screen } from "@testing-library/react-native";

import LegislationProxyScreen from "../../../src/screens/admin/LegislationProxyScreen";
import { adminToolScreens } from "../../../src/screens/admin/adminToolScreens";

const mockApiGet = jest.fn();
jest.mock("../../../src/api/client", () => ({
    apiClient: { get: (...args: unknown[]) => mockApiGet(...args) },
}));

jest.mock("@react-navigation/native", () => ({
    useFocusEffect: (effect: React.EffectCallback) => jest.requireActual("react").useEffect(effect, [effect]),
}));

const ONLINE = {
    state: "online",
    exit_id: "exit1",
    ipv4: "192.0.2.1",
    ipv6: null,
    verified_at_4: 100,
    verified_at_6: null,
    established: 12,
    rejected: 0,
    started_at: 50,
    last_established_at: 100,
    last_rejected_at: null,
};

beforeEach(() => mockApiGet.mockReset());
afterEach(() => jest.useRealTimers());

// @lat: [[mobile-admin-area#The legislation proxy screen]]
it("opens from the admin tool map and displays the latest exit and tunnel status", async () => {
    expect(adminToolScreens.legislation_proxy).toBe("AdminLegislationProxy");
    mockApiGet.mockResolvedValueOnce({ proxy: ONLINE });
    render(<LegislationProxyScreen />);

    expect(await screen.findByText("Exit online")).toBeTruthy();
    expect(mockApiGet).toHaveBeenCalledWith("/admin/legislation_proxy", expect.anything());
    expect(screen.getByText("exit1")).toBeTruthy();
    expect(screen.getByText(/192\.0\.2\.1/)).toBeTruthy();
    expect(screen.getByText("No observation")).toBeTruthy();
    expect(screen.getByText("Established · 12")).toBeTruthy();
    expect(screen.getByText("Rejected · 0")).toBeTruthy();

    mockApiGet.mockResolvedValueOnce({ proxy: { ...ONLINE, state: "blocked", rejected: 1 } });
    await act(async () => {
        screen.getByTestId("admin-legislation-proxy-screen").props.refreshControl.props.onRefresh();
    });

    expect(screen.getByText("Exit blocked")).toBeTruthy();
    expect(screen.getByText("Rejected · 1")).toBeTruthy();
    expect(screen.queryByText("exit1")).toBeNull();
});

it("keeps polling passive and shows the indicator while a pull is pending", async () => {
    jest.useFakeTimers();
    mockApiGet.mockResolvedValueOnce({ proxy: ONLINE });
    render(<LegislationProxyScreen />);
    expect(await screen.findByText("Exit online")).toBeTruthy();

    const refreshControl = () => screen.getByTestId("admin-legislation-proxy-screen").props.refreshControl.props;
    let resolvePoll!: (result: { proxy: typeof ONLINE }) => void;
    mockApiGet.mockReturnValueOnce(
        new Promise((resolve) => {
            resolvePoll = resolve;
        }),
    );
    act(() => jest.advanceTimersByTime(30_000));
    expect(mockApiGet).toHaveBeenCalledTimes(2);
    expect(refreshControl().refreshing).toBe(false);
    expect(screen.getByText("Exit online")).toBeTruthy();

    let resolvePull!: (result: { proxy: typeof ONLINE }) => void;
    mockApiGet.mockReturnValueOnce(
        new Promise((resolve) => {
            resolvePull = resolve;
        }),
    );
    act(() => refreshControl().onRefresh());
    expect(mockApiGet.mock.calls[1][1].signal.aborted).toBe(true);
    expect(refreshControl().refreshing).toBe(true);

    act(() => jest.advanceTimersByTime(30_000));
    expect(mockApiGet).toHaveBeenCalledTimes(3);
    expect(refreshControl().refreshing).toBe(true);

    await act(async () => resolvePull({ proxy: { ...ONLINE, state: "blocked" } }));
    expect(refreshControl().refreshing).toBe(false);
    expect(screen.getByText("Exit blocked")).toBeTruthy();

    await act(async () => resolvePoll({ proxy: ONLINE }));
    expect(screen.getByText("Exit blocked")).toBeTruthy();
});
