import React from "react";
import { act, fireEvent, render, screen } from "@testing-library/react-native";

import { ApiRequestError } from "../../../../src/api/errors";

const mockApiGet = jest.fn();
jest.mock("../../../../src/api/client", () => ({
    apiClient: { get: (...args: unknown[]) => mockApiGet(...args) },
}));

jest.mock("../../../../src/theme/ThemeProvider", () => ({
    useTheme: () => ({ colorScheme: "light" }),
}));

const mockNavigate = jest.fn();
let mockFocused = true;
jest.mock("@react-navigation/native", () => ({
    ...jest.requireActual("@react-navigation/native"),
    useNavigation: () => ({ navigate: mockNavigate }),
    useFocusEffect: (effect: React.EffectCallback) => {
        jest.requireActual("react").useEffect(() => (mockFocused ? effect() : undefined), [effect, mockFocused]);
    },
}));

import BillPickerScreen from "../../../../src/screens/admin/billCreator/BillPickerScreen";

const bill = (id: number, external_id: string, title: string) => ({ id, external_id, title });

const page = {
    bills: [bill(1, "25-0042", "Rent Stabilization"), bill(2, "25-0100", "Tree Canopy Protection")],
    legislators: [],
};

// @lat: [[mobile-bill-creator#The bill picker]]
describe("BillPickerScreen", () => {
    beforeEach(() => {
        jest.clearAllMocks();
        mockApiGet.mockReset();
        mockFocused = true;
    });

    it("lists the bills from the new bill creator page", async () => {
        mockApiGet.mockResolvedValue(page);
        render(<BillPickerScreen />);

        expect(await screen.findByText("25-0042")).toBeTruthy();
        expect(screen.getByText("Tree Canopy Protection")).toBeTruthy();
        expect(mockApiGet).toHaveBeenCalledWith("/admin/bill_creator/new", expect.anything());
    });

    it("offers creation when the locale has no bills", async () => {
        mockApiGet.mockResolvedValue({ bills: [] });
        render(<BillPickerScreen />);

        expect(await screen.findByText("No bills yet.")).toBeTruthy();
        expect(screen.getByRole("button", { name: "New bill" })).toBeTruthy();
    });

    it("filters the bills by external id and by title as the admin types", async () => {
        mockApiGet.mockResolvedValue(page);
        render(<BillPickerScreen />);
        await screen.findByText("25-0042");

        fireEvent.changeText(screen.getByTestId("admin-bill-picker-search-input"), "canopy");
        expect(screen.queryByText("25-0042")).toBeNull();
        expect(screen.getByText("25-0100")).toBeTruthy();

        fireEvent.changeText(screen.getByTestId("admin-bill-picker-search-input"), "0042");
        expect(screen.getByText("25-0042")).toBeTruthy();
        expect(screen.queryByText("25-0100")).toBeNull();

        fireEvent.changeText(screen.getByTestId("admin-bill-picker-search-input"), "no such bill");
        expect(screen.getByText("No bills match your search.")).toBeTruthy();
        expect(screen.getByText("New bill")).toBeTruthy();
    });

    it("opens the bill creator for a tapped bill", async () => {
        mockApiGet.mockResolvedValue(page);
        render(<BillPickerScreen />);

        fireEvent.press(await screen.findByTestId("admin-bill-picker-bill-2"));

        expect(mockNavigate).toHaveBeenCalledWith("AdminBillCreator", { billId: 2 });
    });

    it("refreshes after editing without showing stale rows or clearing the search", async () => {
        const request = Promise.withResolvers<typeof page>();
        mockApiGet.mockResolvedValueOnce(page).mockReturnValueOnce(request.promise);
        const { rerender } = render(<BillPickerScreen />);
        const row = await screen.findByTestId("admin-bill-picker-bill-1");
        fireEvent.changeText(screen.getByTestId("admin-bill-picker-search-input"), "rent");
        fireEvent.press(row);

        mockFocused = false;
        rerender(<BillPickerScreen />);
        expect(mockApiGet).toHaveBeenCalledTimes(1);

        mockFocused = true;
        rerender(<BillPickerScreen />);

        expect(mockApiGet).toHaveBeenCalledTimes(2);
        expect(screen.queryByTestId("admin-bill-picker-bill-1")).toBeNull();
        expect(screen.getByTestId("admin-bill-picker-loading")).toBeTruthy();

        await act(async () => request.resolve({ ...page, bills: [page.bills[1]] }));

        expect(screen.getByText("No bills match your search.")).toBeTruthy();
        expect(screen.getByTestId("admin-bill-picker-search-input")).toHaveProp("value", "rent");
        expect(screen.queryByTestId("admin-bill-picker-bill-1")).toBeNull();
    });

    it("aborts a pull-to-refresh request on blur", async () => {
        const request = Promise.withResolvers<typeof page>();
        mockApiGet.mockResolvedValueOnce(page).mockReturnValueOnce(request.promise);
        const { rerender } = render(<BillPickerScreen />);
        await screen.findByText("25-0042");

        const refreshControl = () => screen.getByTestId("admin-bill-picker-screen").props.refreshControl.props;
        act(() => refreshControl().onRefresh());

        const { signal } = mockApiGet.mock.calls[1][1];
        expect(refreshControl().refreshing).toBe(true);
        expect(signal.aborted).toBe(false);

        mockFocused = false;
        rerender(<BillPickerScreen />);

        expect(signal.aborted).toBe(true);
        await act(async () => request.resolve({ ...page, bills: [] }));
    });

    it("opens the bill creator with no bill for New bill", async () => {
        mockApiGet.mockResolvedValue(page);
        render(<BillPickerScreen />);

        fireEvent.press(await screen.findByTestId("admin-bill-picker-new"));

        expect(mockNavigate).toHaveBeenCalledWith("AdminBillCreator", { billId: null });
    });

    it("shows the server's message when the request fails", async () => {
        mockApiGet.mockRejectedValue(new ApiRequestError("forbidden", "You are not an admin.", undefined, 403));
        render(<BillPickerScreen />);

        expect(await screen.findByText("You are not an admin.")).toBeTruthy();
    });
});
