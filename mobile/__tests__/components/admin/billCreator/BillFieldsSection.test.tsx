import React from "react";
import { act, fireEvent, render, screen, waitFor } from "@testing-library/react-native";

import { ApiRequestError } from "../../../../src/api/errors";

const mockApiGet = jest.fn();
const mockApiPost = jest.fn();
const mockApiPatch = jest.fn();
jest.mock("../../../../src/api/client", () => ({
    apiClient: {
        get: (...args: unknown[]) => mockApiGet(...args),
        post: (...args: unknown[]) => mockApiPost(...args),
        patch: (...args: unknown[]) => mockApiPatch(...args),
    },
}));

jest.mock("../../../../src/hooks/useReachability", () => ({
    useReachability: () => ({ isOnline: true, isResolved: true }),
}));

jest.mock("../../../../src/theme/ThemeProvider", () => ({
    useTheme: () => ({ colorScheme: "light" }),
}));

const baltimore = {
    id: 7,
    name: "baltimore-maryland-united_states",
    default_bill_chamber: "council",
    bill_chambers: ["council"],
};
const maryland = {
    id: 8,
    name: "maryland-maryland-united_states",
    default_bill_chamber: null,
    bill_chambers: ["house", "senate"],
};
let mockBootstrapLocale: Record<string, unknown> | null = baltimore;
let mockSelectedSwayLocaleId: number | null = null;
jest.mock("../../../../src/state/BootstrapContext", () => ({
    useBootstrap: () => ({
        bootstrap: { locale: mockBootstrapLocale, sway_locales: [baltimore, maryland] },
        selectedSwayLocaleId: mockSelectedSwayLocaleId,
    }),
}));

import BillFieldsSection, { type CreatorBill } from "../../../../src/components/admin/billCreator/BillFieldsSection";

const newBill: CreatorBill = {
    id: null,
    external_id: null,
    external_version: null,
    title: null,
    link: null,
    chamber: null,
    status: null,
    active: null,
    introduced_date_time_utc: null,
    house_vote_date_time_utc: null,
    senate_vote_date_time_utc: null,
    legislator_id: null,
    sway_locale_id: null,
};

const savedBill: CreatorBill = {
    ...newBill,
    id: 42,
    external_id: "25-0042",
    external_version: "0",
    title: "Rent Stabilization",
    link: "https://baltimore.legistar.com/25-0042",
    chamber: "council",
    status: "committee",
    active: true,
    introduced_date_time_utc: "2026-01-05T00:00:00.000Z",
    legislator_id: 3,
    sway_locale_id: 7,
    vote: { house_roll_call_vote_number: 12, senate_roll_call_vote_number: null },
};

const legislators = [
    { id: 3, first_name: "zeke", last_name: "cohen", district: { region_code: "MD", number: 1 } },
    { id: 4, first_name: "odette", last_name: "ramos", district: { region_code: "MD", number: 14 } },
];
const destinationRoster = { legislators: [{ id: 9, first_name: "alex", last_name: "smith" }] };

const typeInto = (name: string, text: string) =>
    fireEvent.changeText(screen.getByTestId(`admin-bill-fields-${name}-input`), text);

const choose = (name: string, value: string | number) => {
    fireEvent.press(screen.getByTestId(`admin-bill-fields-${name}-toggle`));
    fireEvent.press(screen.getByTestId(`admin-bill-fields-${name}-option-${value}`));
};

// @lat: [[mobile-bill-creator#Sections#The bill fields section]]
describe("BillFieldsSection", () => {
    beforeEach(() => {
        jest.clearAllMocks();
        mockBootstrapLocale = baltimore;
        mockSelectedSwayLocaleId = null;
    });

    it("asks for a locale before sending anything", () => {
        mockBootstrapLocale = null;
        render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />);

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        expect(screen.getByText("Please select a locale before saving.")).toBeTruthy();
        expect(mockApiPost).not.toHaveBeenCalled();
    });

    it("asks for the chamber before sending anything", () => {
        mockSelectedSwayLocaleId = 8;
        render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />);

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        expect(screen.getByText("Please select the bill chamber before saving.")).toBeTruthy();
        expect(mockApiPost).not.toHaveBeenCalled();
    });

    it("asks for the sponsor before sending anything", () => {
        render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />);

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        expect(screen.getByText("Please select the bill sponsor before saving.")).toBeTruthy();
        expect(mockApiPost).not.toHaveBeenCalled();
    });

    it("omits the sponsor key when updating a bill originally missing a sponsor", async () => {
        const bill = { ...savedBill, legislator_id: null };
        const updatedBill = { ...bill, title: "Updated title" };
        const onSaved = jest.fn();
        mockApiPatch.mockResolvedValue(updatedBill);
        render(<BillFieldsSection billId={42} bill={bill} legislators={legislators} onSaved={onSaved} />);
        typeInto("title", updatedBill.title);

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        await waitFor(() => expect(onSaved).toHaveBeenCalledWith(updatedBill));
        expect(mockApiPatch).toHaveBeenCalledWith("/bills/42", expect.objectContaining({ title: updatedBill.title }));
        expect(mockApiPatch.mock.calls[0][1]).not.toHaveProperty("legislator_id");
    });

    it("submits an explicitly selected sponsor on an existing bill", async () => {
        const bill = { ...savedBill, legislator_id: null };
        const onSaved = jest.fn();
        mockApiPatch.mockResolvedValue({ ...bill, legislator_id: 4 });
        render(<BillFieldsSection billId={42} bill={bill} legislators={legislators} onSaved={onSaved} />);
        choose("legislator_id", 4);

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        await waitFor(() => expect(onSaved).toHaveBeenCalled());
        expect(mockApiPatch).toHaveBeenCalledWith("/bills/42", expect.objectContaining({ legislator_id: 4 }));
    });

    it("refuses a date that is not written as YYYY-MM-DD", () => {
        render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);
        typeInto("introduced_date_time_utc", "Jan 5");

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        expect(screen.getByText("Enter the date as YYYY-MM-DD.")).toBeTruthy();
        expect(mockApiPatch).not.toHaveBeenCalled();
    });

    it("keeps the chamber fixed when the locale has one chamber", () => {
        render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />);

        expect(screen.getByTestId("admin-bill-fields-chamber-toggle").props.accessibilityState).toEqual(
            expect.objectContaining({ disabled: true }),
        );
        expect(screen.getByText("council")).toBeTruthy();
    });

    it("creates a bill with the locale, news usage, status, chamber and sponsor, then shows it", async () => {
        const onSaved = jest.fn();
        mockApiPost.mockResolvedValue({ ...savedBill, title: "Rent Stabilization Act" });
        render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={onSaved} />);
        typeInto("external_id", "25-0042");
        typeInto("title", "Rent Stabilization");
        typeInto("link", "https://baltimore.legistar.com/25-0042");
        typeInto("introduced_date_time_utc", "2026-01-05");
        choose("legislator_id", 3);

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        await waitFor(() =>
            expect(mockApiPost).toHaveBeenCalledWith(
                "/bills",
                expect.objectContaining({
                    sway_locale_id: 7,
                    news_usage: "none",
                    status: "committee",
                    chamber: "council",
                    legislator_id: 3,
                    external_id: "25-0042",
                    title: "Rent Stabilization",
                    active: true,
                    introduced_date_time_utc: "2026-01-05T00:00:00.000Z",
                }),
            ),
        );
        expect(await screen.findByText("Bill saved.")).toBeTruthy();
        expect(screen.getByTestId("admin-bill-fields-title-input").props.value).toBe("Rent Stabilization Act");
        expect(onSaved).toHaveBeenCalledWith(expect.objectContaining({ id: 42 }));
    });

    it("keeps the new locale's form when the previous locale's save finishes", async () => {
        const request = Promise.withResolvers<CreatorBill>();
        mockApiPost.mockReturnValueOnce(request.promise);
        const onSaved = jest.fn();
        const form = () => (
            <BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={onSaved} />
        );
        const { rerender } = render(form());
        choose("legislator_id", 3);
        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));
        expect(mockApiPost).toHaveBeenCalledWith("/bills", expect.objectContaining({ sway_locale_id: 7 }));

        mockSelectedSwayLocaleId = 8;
        rerender(form());
        await act(async () => request.resolve(savedBill));

        expect(onSaved).not.toHaveBeenCalled();
        expect(screen.getByTestId("admin-bill-fields-title-input").props.value).toBe("");
    });

    it("updates a saved bill with its current fields", async () => {
        mockApiPatch.mockResolvedValue({ ...savedBill, status: "passed" });
        render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);
        choose("status", "passed");

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        await waitFor(() =>
            expect(mockApiPatch).toHaveBeenCalledWith(
                "/bills/42",
                expect.objectContaining({
                    sway_locale_id: 7,
                    news_usage: "none",
                    status: "passed",
                    chamber: "council",
                    legislator_id: 3,
                    house_roll_call_vote_number: "12",
                }),
            ),
        );
        expect(await screen.findByText("Bill saved.")).toBeTruthy();
        expect(screen.getByText("Passed")).toBeTruthy();
    });

    it("shows the server's field errors under their fields", async () => {
        mockApiPatch.mockRejectedValue(
            new ApiRequestError("validation_failed", "Validation failed.", { title: ["Title can't be blank"] }, 422),
        );
        render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);
        typeInto("title", "");

        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        expect(await screen.findByText("Title can't be blank")).toBeTruthy();
        expect(screen.getByText("Validation failed.")).toBeTruthy();
        expect(screen.queryByText("Bill saved.")).toBeNull();
    });

    // @lat: [[mobile-bill-creator#Sections#The bill fields section#The summary field]]
    describe("the summary field", () => {
        it("creates a new bill with its summary and succeeds", async () => {
            const onSaved = jest.fn();
            mockApiPost.mockResolvedValue({ ...savedBill, summary: "Caps yearly rent increases." });
            render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={onSaved} />);
            typeInto("external_id", "25-0042");
            typeInto("title", "Rent Stabilization");
            choose("legislator_id", 3);
            typeInto("summary", "Caps yearly rent increases.");

            fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

            await waitFor(() =>
                expect(mockApiPost).toHaveBeenCalledWith(
                    "/bills",
                    expect.objectContaining({ summary: "Caps yearly rent increases.", news_usage: "none" }),
                ),
            );
            expect(await screen.findByText("Bill saved.")).toBeTruthy();
            expect(onSaved).toHaveBeenCalledWith(expect.objectContaining({ id: 42 }));
        });

        it("starts from the saved summary and publishes an edit with news usage none", async () => {
            mockApiPatch.mockResolvedValue({ ...savedBill, summary: "Caps rent increases at 3%." });
            render(
                <BillFieldsSection
                    billId={42}
                    bill={{ ...savedBill, summary: "Caps rent increases." }}
                    legislators={legislators}
                    onSaved={jest.fn()}
                />,
            );
            expect(screen.getByTestId("admin-bill-fields-summary-input").props.value).toBe("Caps rent increases.");
            typeInto("summary", "Caps rent increases at 3%.");

            fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

            await waitFor(() =>
                expect(mockApiPatch).toHaveBeenCalledWith(
                    "/bills/42",
                    expect.objectContaining({ summary: "Caps rent increases at 3%.", news_usage: "none" }),
                ),
            );
            expect(await screen.findByText("Bill saved.")).toBeTruthy();
        });

        it("shows each reason the server gives for refusing the summary", async () => {
            mockApiPatch.mockRejectedValue(
                new ApiRequestError(
                    "validation_failed",
                    "Manual summary publication failed validation.",
                    {
                        status: "news_usage_mismatch",
                        errors: ["The summary links to news but declares no news use.", "Remove the link."],
                    },
                    422,
                ),
            );
            render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);
            typeInto("summary", "Read [the Banner](https://thebaltimorebanner.com/rent).");

            fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

            expect(await screen.findByText("The summary links to news but declares no news use.")).toBeTruthy();
            expect(screen.getByText("Remove the link.")).toBeTruthy();
            expect(screen.getByText("Manual summary publication failed validation.")).toBeTruthy();
            expect(screen.queryByTestId("admin-bill-fields-status-error")).toBeNull();
            expect(screen.queryByText("Bill saved.")).toBeNull();
        });

        it("shows the server's blank-summary error under the summary", async () => {
            mockApiPost.mockRejectedValue(
                new ApiRequestError(
                    "validation_failed",
                    "Validation failed.",
                    { summary: ["Summary can't be blank"] },
                    422,
                ),
            );
            render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />);
            choose("legislator_id", 3);

            fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

            expect(await screen.findByTestId("admin-bill-fields-summary-error")).toHaveTextContent(
                "Summary can't be blank",
            );
        });

        // @lat: [[mobile-bill-creator#Sections#The bill fields section#Declaring news evidence]]
        describe("declaring news evidence", () => {
            const citable = {
                id: 9,
                approved: true,
                has_text: true,
                url: "https://www.thebaltimorebanner.com/rent",
                title: "Council weighs rent cap",
                source_name: "The Baltimore Banner",
            };

            it("publishes a summary that cites approved news with the web's declaration", async () => {
                mockApiPatch.mockResolvedValue(savedBill);
                render(
                    <BillFieldsSection
                        billId={42}
                        bill={savedBill}
                        legislators={legislators}
                        newsArticles={[citable]}
                        onSaved={jest.fn()}
                    />,
                );
                typeInto("summary", "Rents rose 9% ([Banner](https://www.thebaltimorebanner.com/rent)).");
                fireEvent.press(screen.getByTestId("admin-news-evidence-cited"));

                expect(screen.getByTestId("admin-news-evidence-article-9")).toBeTruthy();

                fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

                await waitFor(() =>
                    expect(mockApiPatch).toHaveBeenCalledWith(
                        "/bills/42",
                        expect.objectContaining({
                            summary: "Rents rose 9% ([Banner](https://www.thebaltimorebanner.com/rent)).",
                            news_usage: "cited",
                            source_uses: [],
                        }),
                    ),
                );
                expect(await screen.findByText("Bill saved.")).toBeTruthy();
            });

            it("declares no news by default", async () => {
                mockApiPatch.mockResolvedValue(savedBill);
                render(
                    <BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />,
                );

                fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

                await waitFor(() =>
                    expect(mockApiPatch).toHaveBeenCalledWith(
                        "/bills/42",
                        expect.objectContaining({ news_usage: "none", source_uses: [] }),
                    ),
                );
            });

            it("shows why the server refused a cited summary", async () => {
                mockApiPatch.mockRejectedValue(
                    new ApiRequestError(
                        "validation_failed",
                        "Manual summary publication failed validation.",
                        {
                            status: "unsupported_grounding",
                            errors: [
                                "Citation URL https://example.com/x does not belong to an approved news article for this bill",
                            ],
                        },
                        422,
                    ),
                );
                render(
                    <BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />,
                );
                typeInto("summary", "See [this](https://example.com/x).");
                fireEvent.press(screen.getByTestId("admin-news-evidence-cited"));

                fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

                expect(
                    await screen.findByText(
                        "Citation URL https://example.com/x does not belong to an approved news article for this bill",
                    ),
                ).toBeTruthy();
                expect(screen.getByText("Manual summary publication failed validation.")).toBeTruthy();
                expect(screen.queryByText("Bill saved.")).toBeNull();
            });
        });

        it("previews the summary as markdown", () => {
            render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);
            typeInto("summary", "Caps **rent** increases.");

            expect(screen.getByTestId("admin-bill-fields-summary-preview")).toHaveTextContent("Caps rent increases.");
        });
    });

    it("initializes a new bill with the locale resolved from selectedSwayLocaleId", async () => {
        mockSelectedSwayLocaleId = 8;
        mockApiPost.mockResolvedValue({ ...savedBill, id: 99, sway_locale_id: 8, chamber: "house" });
        render(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />);

        expect(screen.queryByTestId("admin-bill-fields-sway_locale_id-toggle")).toBeNull();
        expect(screen.getByTestId("admin-bill-fields-chamber-toggle").props.accessibilityState).not.toEqual(
            expect.objectContaining({ disabled: true }),
        );
    });

    it("syncs sway_locale_id, chamber, and clears sponsor when selectedSwayLocaleId changes for a new bill while preserving typed fields", () => {
        mockSelectedSwayLocaleId = 7;
        const { rerender } = render(
            <BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />,
        );
        typeInto("external_id", "25-0042");
        typeInto("title", "Rent Stabilization");
        typeInto("summary", "Caps yearly rent increases.");
        choose("legislator_id", 3);

        mockSelectedSwayLocaleId = 8;
        rerender(<BillFieldsSection billId={null} bill={newBill} legislators={legislators} onSaved={jest.fn()} />);

        expect(screen.getByTestId("admin-bill-fields-chamber-toggle").props.accessibilityLabel).toBe(
            "Chamber, not selected",
        );
        expect(screen.getByTestId("admin-bill-fields-chamber-toggle").props.accessibilityState).not.toEqual(
            expect.objectContaining({ disabled: true }),
        );
        expect(screen.getByTestId("admin-bill-fields-legislator_id-toggle").props.accessibilityLabel).toBe(
            "Legislator Sponsor, not selected",
        );
        expect(screen.getByTestId("admin-bill-fields-external_id-input").props.value).toBe("25-0042");
        expect(screen.getByTestId("admin-bill-fields-title-input").props.value).toBe("Rent Stabilization");
        expect(screen.getByTestId("admin-bill-fields-summary-input").props.value).toBe("Caps yearly rent increases.");
    });

    it("submits a deliberate bill locale edit separately from the selected Sway locale", async () => {
        mockSelectedSwayLocaleId = 7;
        mockApiGet.mockResolvedValueOnce(destinationRoster);
        mockApiPatch.mockResolvedValue({ ...savedBill, sway_locale_id: 8, chamber: "house", legislator_id: 9 });
        render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);

        choose("sway_locale_id", 8);
        expect(mockApiGet).toHaveBeenCalledWith(
            "/admin/bill_creator/new?bill_creator_tab=creator&sway_locale_id=8",
            expect.anything(),
        );
        choose("chamber", "house");
        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));
        expect(screen.getByText("Please select the bill sponsor before saving.")).toBeTruthy();
        expect(mockApiPatch).not.toHaveBeenCalled();
        await waitFor(() => expect(screen.getByLabelText("Legislator Sponsor, not selected")).toBeEnabled());
        fireEvent.press(screen.getByTestId("admin-bill-fields-legislator_id-toggle"));
        expect(screen.queryByText("Cohen, Zeke (MD - 1)")).toBeNull();
        fireEvent.press(screen.getByText("Smith, Alex"));
        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));

        await waitFor(() =>
            expect(mockApiPatch).toHaveBeenCalledWith(
                "/bills/42?sway_locale_id=8",
                expect.objectContaining({ sway_locale_id: 8, legislator_id: 9 }),
            ),
        );
    });

    it("requires a sponsor even on a provisional bill move and allows retry after a roster failure", async () => {
        mockApiGet.mockRejectedValueOnce(new Error("Offline")).mockResolvedValueOnce(destinationRoster);
        render(
            <BillFieldsSection
                billId={42}
                bill={{ ...savedBill, legislator_id: null }}
                legislators={legislators}
                onSaved={jest.fn()}
            />,
        );

        choose("sway_locale_id", 8);
        choose("chamber", "house");
        const retry = await screen.findByText("Retry loading sponsors");
        expect(screen.getByTestId("admin-bill-fields-legislator_id-toggle")).toBeDisabled();
        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));
        expect(mockApiPatch).not.toHaveBeenCalled();
        fireEvent.press(retry);
        await waitFor(() => expect(screen.getByLabelText("Legislator Sponsor, not selected")).toBeEnabled());
        fireEvent.press(screen.getByTestId("admin-bill-fields-save"));
        expect(mockApiPatch).not.toHaveBeenCalled();
        choose("legislator_id", 9);
        expect(screen.getByText("Smith, Alex")).toBeTruthy();
    });

    it("restores the original roster when switching back and ignores a late destination response", async () => {
        const request = Promise.withResolvers<typeof destinationRoster>();
        mockApiGet.mockReturnValueOnce(request.promise);
        render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);

        choose("sway_locale_id", 8);
        expect(screen.getByTestId("admin-bill-fields-legislator_id-toggle")).toBeDisabled();
        choose("sway_locale_id", 7);
        await act(async () => request.resolve(destinationRoster));

        expect(screen.getByText("Cohen, Zeke (MD - 1)")).toBeTruthy();
        fireEvent.press(screen.getByTestId("admin-bill-fields-legislator_id-toggle"));
        expect(screen.getByText("Ramos, Odette (MD - 14)")).toBeTruthy();
        expect(screen.queryByText("Smith, Alex")).toBeNull();
        expect(mockApiGet).toHaveBeenCalledTimes(1);
    });

    it("preserves same-locale edits and explains when the destination has no active sponsors", async () => {
        mockApiGet.mockResolvedValueOnce({ legislators: [] });
        render(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);
        choose("legislator_id", 4);
        choose("sway_locale_id", 7);
        expect(screen.getByText("Ramos, Odette (MD - 14)")).toBeTruthy();
        expect(mockApiGet).not.toHaveBeenCalled();

        choose("sway_locale_id", 8);
        expect(await screen.findByText("No active sponsors in this locale.")).toBeTruthy();
        expect(screen.getByTestId("admin-bill-fields-legislator_id-toggle")).toBeDisabled();
        expect(screen.queryByText("Ramos, Odette (MD - 14)")).toBeNull();
    });

    it("does not overwrite fields when selectedSwayLocaleId changes on a saved bill", () => {
        mockSelectedSwayLocaleId = 7;
        const { rerender } = render(
            <BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />,
        );

        mockSelectedSwayLocaleId = 8;
        rerender(<BillFieldsSection billId={42} bill={savedBill} legislators={legislators} onSaved={jest.fn()} />);

        expect(screen.getByTestId("admin-bill-fields-sway_locale_id-toggle").props.accessibilityLabel).toBe(
            "Bill locale, Baltimore, Maryland, United States",
        );
        expect(screen.getByTestId("admin-bill-fields-chamber-toggle").props.accessibilityLabel).toBe(
            "Chamber, council",
        );
        expect(screen.getByTestId("admin-bill-fields-legislator_id-toggle").props.accessibilityLabel).toBe(
            "Legislator Sponsor, Cohen, Zeke (MD - 1)",
        );
    });
});
