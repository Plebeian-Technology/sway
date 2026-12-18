import React from "react";
import { ActionSheetIOS, Alert } from "react-native";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react-native";

import PipelineRunsScreen from "../../../src/screens/admin/PipelineRunsScreen";
import BillCreatorScreen from "../../../src/screens/admin/billCreator/BillCreatorScreen";
import BillPickerScreen from "../../../src/screens/admin/billCreator/BillPickerScreen";

const mockGet = jest.fn();
const mockPost = jest.fn();
const mockGoBack = jest.fn();
const mockRefetch = jest.fn();
const mockBaltimore = {
    id: 7,
    city: "baltimore",
    name: "baltimore-maryland-united_states",
    default_bill_chamber: "council",
    bill_chambers: ["council"],
};
const mockMaryland = {
    id: 8,
    city: "maryland",
    name: "maryland-maryland-united_states",
    bill_chambers: ["house", "senate"],
};
let mockSelectedId: number | null;

jest.mock("expo", () => ({
    ...jest.requireActual<typeof import("expo")>("expo"),
    requireOptionalNativeModule: jest.fn(),
}));

jest.mock("../../../src/state/BootstrapContext", () => {
    const useBootstrap = () => ({
        bootstrap: { locale: mockBaltimore, sway_locales: [mockBaltimore, mockMaryland] },
        selectedSwayLocaleId: mockSelectedId,
        refetch: mockRefetch,
    });
    return { useBootstrap, useOptionalBootstrap: useBootstrap };
});
jest.mock("../../../src/api/client", () => ({
    apiClient: {
        get: (...args: unknown[]) => mockGet(...args),
        post: (...args: unknown[]) => mockPost(...args),
    },
}));
jest.mock("../../../src/hooks/useReachability", () => ({
    useReachability: () => ({ isOnline: true, isResolved: true }),
}));
jest.mock("../../../src/theme/ThemeProvider", () => ({ useTheme: () => ({ colorScheme: "light" }) }));
jest.mock("@react-navigation/native", () => ({
    useNavigation: () => ({ goBack: mockGoBack }),
    useFocusEffect: (effect: React.EffectCallback) => jest.requireActual("react").useEffect(effect, [effect]),
}));

const creator = (billId: number | null, fromPipelineRuns = false) => (
    <BillCreatorScreen route={{ key: "creator", name: "AdminBillCreator", params: { billId, fromPipelineRuns } }} />
);

const choose = (id: number) => {
    const showSheet = jest.spyOn(ActionSheetIOS, "showActionSheetWithOptions").mockImplementation(() => {});
    fireEvent.press(screen.getByTestId("locale-picker-trigger"));
    const [, select] = showSheet.mock.calls.at(-1)!;
    act(() => select(id === 7 ? 1 : 2));
};

const bill = { id: 42, external_id: "25-0042", title: "Rent stabilization", sway_locale_id: 7 };

// @lat: [[mobile-bill-creator#Switching Sway locales]]
describe("Bill Creator Sway locale", () => {
    beforeEach(() => {
        jest.clearAllMocks();
        mockSelectedId = null;
        mockRefetch.mockImplementation((id) => {
            mockSelectedId = id;
            return Promise.resolve(true);
        });
    });

    afterEach(() => jest.restoreAllMocks());

    it("scopes history to the bootstrap default, then replaces old runs while loading another locale", async () => {
        mockGet.mockResolvedValueOnce({ runs: [{ id: 41, status: "queued", kind: "all_bills" }] });
        const { rerender } = render(<PipelineRunsScreen />);
        expect(screen.getByText("Baltimore, Maryland, United States")).toBeTruthy();
        await screen.findByText("Run #41");
        expect(mockGet).toHaveBeenCalledWith("/pipeline_runs?sway_locale_id=7", expect.anything());

        mockGet.mockRejectedValueOnce(new Error("No connection"));
        choose(8);
        rerender(<PipelineRunsScreen />);
        expect(screen.queryByText("Run #41")).toBeNull();
        expect(screen.getByTestId("admin-pipeline-runs-loading")).toBeTruthy();
        expect(await screen.findByText("No connection")).toBeTruthy();
        expect(screen.getByText("Maryland, United States")).toBeTruthy();
        expect(mockGet).toHaveBeenLastCalledWith("/pipeline_runs?sway_locale_id=8", expect.anything());

        mockGet.mockResolvedValueOnce({ runs: [] });
        choose(7);
        rerender(<PipelineRunsScreen />);
        await screen.findByText("No pipeline runs yet.");
        expect(screen.getByText("Baltimore, Maryland, United States")).toBeTruthy();
    });

    it("clears the search and prior bill list when choosing another locale", async () => {
        mockGet.mockResolvedValueOnce({ bills: [bill] }).mockResolvedValueOnce({
            bills: [{ ...bill, external_id: "HB100", title: "Transit" }],
        });
        const { rerender } = render(<BillPickerScreen />);
        await screen.findByText("25-0042");
        fireEvent.changeText(screen.getByTestId("admin-bill-picker-search-input"), "Rent");

        choose(8);
        rerender(<BillPickerScreen />);
        expect(screen.queryByText("25-0042")).toBeNull();
        expect(await screen.findByText("HB100")).toBeTruthy();
        expect(screen.getByTestId("admin-bill-picker-search-input").props.value).toBe("");
    });

    it("preserves new bill text while replacing the sponsor roster", async () => {
        const sponsor = { id: 3, first_name: "zeke", last_name: "cohen" };
        const request = Promise.withResolvers<{ legislators: (typeof sponsor)[] }>();
        mockGet.mockResolvedValueOnce({ legislators: [sponsor] }).mockReturnValueOnce(request.promise);
        const { rerender } = render(creator(null));
        fireEvent.changeText(await screen.findByTestId("admin-bill-fields-title-input"), "Transit");
        fireEvent.press(screen.getByTestId("admin-bill-fields-legislator_id-toggle"));
        fireEvent.press(screen.getByTestId("admin-bill-fields-legislator_id-option-3"));

        choose(8);
        rerender(creator(null));
        expect(screen.queryByText("Cohen, Zeke")).toBeNull();
        expect(screen.getByTestId("admin-bill-creator-loading")).toBeTruthy();
        await act(async () => request.resolve({ legislators: [] }));
        expect(screen.queryByTestId("admin-bill-creator-loading")).toBeNull();
        expect(screen.getByTestId("admin-bill-fields-title-input").props.value).toBe("Transit");
        expect(screen.getByTestId("admin-bill-fields-legislator_id-toggle")).toHaveProp(
            "accessibilityLabel",
            "Legislator Sponsor, not selected",
        );
        expect(screen.queryByTestId("admin-bill-fields-sway_locale_id-toggle")).toBeNull();
    });

    it("drops a pinned run and submits all bills only for the new locale", async () => {
        const run = { id: 41, status: "completed", kind: "all_bills" };
        mockGet.mockResolvedValue({ recent_pipeline_runs: [run], legislation_pipeline_run: run });
        const { rerender } = render(creator(null, true));
        fireEvent.press(await screen.findByTestId("admin-run-selector-toggle"));
        fireEvent.press(screen.getByTestId("admin-run-selector-option-41"));
        await waitFor(() => expect(screen.getByTestId("admin-run-selector-current")).toHaveTextContent(/Run #41/));

        mockGet.mockResolvedValue({ selected_stages: ["fetch-bills"] });
        choose(8);
        rerender(creator(null, true));
        expect(screen.queryByTestId("admin-run-selector-current")).toBeNull();
        expect(screen.queryByTestId("admin-pipeline-run")).toBeNull();
        fireEvent.press(await screen.findByText("Run pipeline for all bills in Maryland"));
        await waitFor(() =>
            expect(mockPost).toHaveBeenCalledWith(
                "/bills/run_pipeline",
                expect.objectContaining({ bill_id: null, sway_locale_id: 8, stages: ["fetch-bills"] }),
            ),
        );
    });

    it("ignores a late queue acknowledgement after switching locales", async () => {
        const request = Promise.withResolvers<null>();
        mockGet.mockResolvedValue({ selected_stages: ["fetch-bills"] });
        mockPost.mockReturnValueOnce(request.promise);
        const { rerender } = render(creator(null, true));
        fireEvent.press(await screen.findByText("Run pipeline for all bills in Baltimore"));

        choose(8);
        rerender(creator(null, true));
        await screen.findByText("Run pipeline for all bills in Maryland");
        await act(async () => request.resolve(null));

        expect(screen.getByText("Run pipeline for all bills in Maryland")).toBeTruthy();
        expect(mockGet).toHaveBeenCalledTimes(2);
        expect(mockPost).toHaveBeenCalledWith("/bills/run_pipeline", expect.objectContaining({ sway_locale_id: 7 }));
    });

    it.each([false, true])(
        "confirms leaving a saved bill before switching fromPipelineRuns=%s",
        async (fromPipelineRuns) => {
            mockGet.mockResolvedValue({ bill });
            const alert = jest.spyOn(Alert, "alert").mockImplementation(() => {});
            render(creator(42, fromPipelineRuns));
            await screen.findByText("25-0042");
            choose(7);
            expect(alert).not.toHaveBeenCalled();

            choose(8);
            expect(alert.mock.calls[0][2]?.[0]).toMatchObject({ text: "Cancel", style: "cancel" });
            expect(mockGoBack).not.toHaveBeenCalled();
            expect(mockRefetch).not.toHaveBeenCalled();
            act(() => alert.mock.calls[0][2]?.[1].onPress?.());
            expect(mockRefetch).toHaveBeenCalledWith(8);
            expect(mockGoBack).toHaveBeenCalledTimes(1);
            expect(mockPost).not.toHaveBeenCalled();
        },
    );
});
