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
