import React from "react";
import { FlatList } from "react-native";
import { act, fireEvent, render, screen, waitFor, within } from "@testing-library/react-native";

const mockApiGet = jest.fn();
jest.mock("react-native-svg", () => {
    /* oxlint-disable @typescript-eslint/no-require-imports */
    const ReactMod = require("react");
    const RNMod = require("react-native");
    /* oxlint-enable @typescript-eslint/no-require-imports */
    return {
        ...jest.requireActual("react-native-svg"),
        SvgUri: ({ uri, testID, fallback }: { uri: string; testID?: string; fallback?: React.ReactNode }) =>
            uri.includes("missing-flag")
                ? fallback
                : ReactMod.createElement(RNMod.View, { testID, accessibilityLabel: uri }),
    };
});

jest.mock("../../src/api/client", () => ({
    apiClient: {
        get: (...args: unknown[]) => mockApiGet(...args),
    },
}));

const mockShareBill = jest.fn(async () => {});
jest.mock("../../src/hooks/useShareBill", () => ({
    useShareBill: () => ({ shareBill: mockShareBill }),
}));

let mockReachability = { isOnline: true, isResolved: true };
jest.mock("../../src/hooks/useReachability", () => ({
    useReachability: () => mockReachability,
}));

const mockDispatch = jest.fn();
const mockGetParent = jest.fn(() => ({ navigate: jest.fn() }));
let mockFocusCallbacks: (() => void | (() => void))[] = [];
jest.mock("@react-navigation/native", () => {
    /* oxlint-disable @typescript-eslint/no-require-imports */
    const ReactMod = require("react");
    /* oxlint-enable @typescript-eslint/no-require-imports */
    return {
        ...jest.requireActual("@react-navigation/native"),
        useNavigation: () => ({ dispatch: mockDispatch, getParent: mockGetParent }),
        DrawerActions: { openDrawer: () => ({ type: "OPEN_DRAWER" }) },
        useFocusEffect: (cb: () => void | (() => void)) => {
            ReactMod.useEffect(() => {
                mockFocusCallbacks.push(cb);
                const cleanup = cb();
                return () => {
                    mockFocusCallbacks = mockFocusCallbacks.filter((fn) => fn !== cb);
                    if (typeof cleanup === "function") cleanup();
                };
            }, [cb]);
        },
    };
});

jest.mock("../../src/components/SkeletonCard", () => {
    /* oxlint-disable @typescript-eslint/no-require-imports */
    const ReactMod = require("react");
    const RNMod = require("react-native");
    /* oxlint-enable @typescript-eslint/no-require-imports */
    return {
        SkeletonCard: ({ testID }: { testID?: string }) =>
            ReactMod.createElement(RNMod.View, { testID: testID ?? "skeleton-card" }),
        default: ({ testID }: { testID?: string }) =>
            ReactMod.createElement(RNMod.View, { testID: testID ?? "skeleton-card" }),
    };
});

jest.mock("expo-haptics", () => ({
    impactAsync: jest.fn(async () => {}),
    ImpactFeedbackStyle: { Light: "Light" },
}));

jest.mock("react-native-safe-area-context", () => ({
    useSafeAreaInsets: () => ({ top: 0, bottom: 0, left: 0, right: 0 }),
    SafeAreaProvider: ({ children }: { children: React.ReactNode }) => children,
}));

let mockColorScheme: "light" | "dark" = "light";
jest.mock("../../src/theme/ThemeProvider", () => ({
    useTheme: () => ({ colorScheme: mockColorScheme }),
    ThemeProvider: ({ children }: { children: React.ReactNode }) => children,
}));

import FeedScreen from "../../src/screens/FeedScreen";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import type { IFeedBill, IFeedItem } from "../../src/components/feed/types";

function makeNav() {
    return { navigate: jest.fn() };
}

const TODAY_ISO = new Date().toISOString();
const YESTERDAY_ISO = new Date(Date.now() - 86_400_000).toISOString();

const ALL_KIND_ITEMS: IFeedItem[] = [
    {
        key: "botm-1",
        kind: "bill_of_the_month_released",
        occurred_at: "2026-04-01T00:00:00Z",
        sway_locale: { id: 1, name: "Baltimore", slug: "baltimore-maryland-united_states" },
        bill: {
            id: 101,
            external_id: "CB-26-0101",
            title: "Clean Harbor Act",
            summary: "Requires stormwater capture on new waterfront developments.",
            view_count: 82,
            share_count: 5,
            summary_ai_unreviewed: false,
        },
        legislator: null,
        legislators: [],
        organization: null,
        user_support: null,
        legislator_support: null,
        agreement: null,
    },
    {
        key: "leg-vote-1",
        kind: "legislator_voted",
        occurred_at: TODAY_ISO,
        sway_locale: { id: 2, name: "Maryland", slug: "maryland-maryland-united_states" },
        bill: {
            id: 102,
            external_id: "HB-204",
            title: "Transit Funding Expansion",
            summary: null,
            view_count: 110,
            share_count: 9,
            summary_ai_unreviewed: false,
        },
        legislator: {
            id: 7,
            full_name: "Del. Maya Patel",
            title: "Delegate",
            district_name: "District 46",
            photo_url: null,
        },
        legislators: [],
        organization: null,
        user_support: "FOR",
        legislator_support: "FOR",
        agreement: "agree",
    },
    {
        key: "leg-vote-2",
        kind: "legislator_voted",
        occurred_at: YESTERDAY_ISO,
        sway_locale: { id: 2, name: "Maryland", slug: "maryland-maryland-united_states" },
        bill: {
            id: 103,
            external_id: "SB-88",
            title: "Grid Modernization Bill",
            summary: null,
            view_count: 41,
            share_count: 2,
            summary_ai_unreviewed: false,
        },
        legislator: {
            id: 8,
            full_name: "Sen. Carlos Ruiz",
            title: "Senator",
            district_name: "District 46",
            photo_url: null,
        },
        legislators: [],
        organization: null,
        user_support: "FOR",
        legislator_support: "AGAINST",
        agreement: "differ",
    },
    {
        key: "org-pos-1",
        kind: "organization_position_taken",
        occurred_at: YESTERDAY_ISO,
        sway_locale: { id: 2, name: "Maryland", slug: "maryland-maryland-united_states" },
        bill: {
            id: 104,
            external_id: "HB-512",
            title: "Tenant Right to Counsel",
            summary: null,
            view_count: 64,
            share_count: 7,
            summary_ai_unreviewed: false,
        },
        legislator: null,
        legislators: [],
        organization: {
            id: 12,
            name: "Maryland Renters United",
            support: "Support",
        },
        user_support: null,
        legislator_support: null,
        agreement: null,
    },
    {
        key: "term-1",
        kind: "legislative_term_began",
        occurred_at: "2026-01-14T00:00:00Z",
        sway_locale: { id: 2, name: "Maryland", slug: "maryland-maryland-united_states" },
        bill: null,
        legislator: null,
        legislators: [],
        organization: null,
        user_support: null,
        legislator_support: null,
        agreement: null,
    },
    {
        key: "reps-1",
        kind: "representatives_found",
        occurred_at: "2026-01-05T12:00:00Z",
        sway_locale: null,
        bill: null,
        legislator: null,
        legislators: [
            {
                id: 7,
                full_name: "Del. Maya Patel",
                title: "Delegate",
                district_name: "District 46",
                photo_url: null,
            },
        ],
        organization: null,
        user_support: null,
        legislator_support: null,
        agreement: null,
    },
    {
        key: "joined-1",
        kind: "user_joined",
        occurred_at: "2026-01-05T11:55:00Z",
        sway_locale: null,
        bill: null,
        legislator: null,
        legislators: [],
        organization: null,
        user_support: null,
        legislator_support: null,
        agreement: null,
    },
];

describe("FeedScreen", () => {
    beforeEach(() => {
        jest.clearAllMocks();
        mockApiGet.mockReset();
        mockColorScheme = "light";
        mockReachability = { isOnline: true, isResolved: true };
        mockFocusCallbacks = [];
    });

    it("renders all 6 feed item kinds with parity copy, locale flags, date headings, vote comparison, and counts", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: ALL_KIND_ITEMS,
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await waitFor(() => expect(screen.getByText("Clean Harbor Act")).toBeTruthy());

        expect(screen.getByText(PARITY_COPY.feed.dateHeadings.today)).toBeTruthy();
        expect(screen.getByText(PARITY_COPY.feed.dateHeadings.yesterday)).toBeTruthy();

        const flags = screen.getAllByTestId("feed-locale-flag");
        expect(flags.some((flag) => flag.props.source)).toBe(true);
        expect(flags.map((flag) => flag.props.accessibilityLabel)).toContain(
            "https://app.sway.vote/images/flags/maryland-maryland-united_states.svg",
        );
        expect(screen.queryByText("BAL")).toBeNull();
        expect(screen.getByText(/Baltimore/)).toBeTruthy();
        expect(screen.getByText(/released the April Bill of the Month/)).toBeTruthy();
        expect(screen.getByText("CB-26-0101")).toBeTruthy();
        expect(screen.getByText("Requires stormwater capture on new waterfront developments.")).toBeTruthy();
        expect(screen.queryByText(/^\d+ voted$/)).toBeNull();
        expect(screen.getByText(PARITY_COPY.feed.viewedCount(82))).toBeTruthy();
        expect(screen.getByText(PARITY_COPY.feed.sharedCount(5))).toBeTruthy();

        expect(screen.getAllByText(/voted on a bill you voted on/).length).toBeGreaterThanOrEqual(1);
        expect(screen.getByText(PARITY_COPY.feed.voteLabels.agree)).toBeTruthy();
        expect(screen.getByText(PARITY_COPY.feed.voteLabels.differ)).toBeTruthy();

        expect(screen.getByText(/Maryland Renters United/)).toBeTruthy();
        expect(screen.getByText(/Sway recorded that Maryland Renters United supports a Maryland bill/)).toBeTruthy();

        expect(screen.getByText(PARITY_COPY.feed.legislativeTermBegan("Maryland"))).toBeTruthy();

        expect(screen.getByText(/found your representatives/)).toBeTruthy();
        expect(screen.getByText(PARITY_COPY.feed.seeYourRepresentatives)).toBeTruthy();

        expect(screen.getByText(/joined Sway/)).toBeTruthy();
        expect(screen.getByText(PARITY_COPY.feed.userJoinedSummary)).toBeTruthy();
    });

    it.each([
        ["botm-1", "lucide-landmark"],
        ["leg-vote-1", "lucide-user"],
        ["org-pos-1", "lucide-building2"],
        ["term-1", "lucide-landmark"],
        ["reps-1", null],
        ["joined-1", null],
    ])("shows the subject icon in the header of feed item %s", async (itemKey, iconTestId) => {
        mockApiGet.mockResolvedValueOnce({
            items: ALL_KIND_ITEMS,
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        const row = await screen.findByTestId(`feed-item-${itemKey}`);
        const subjectIconTestIds = ["lucide-landmark", "lucide-user", "lucide-building2"];

        subjectIconTestIds.forEach((testId) => {
            const expectedCount = testId === iconTestId ? 1 : 0;
            expect(within(row).queryAllByTestId(testId)).toHaveLength(expectedCount);
        });
    });

    it("falls back to the locale abbreviation when the flag cannot load", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [
                {
                    ...ALL_KIND_ITEMS.find((item) => item.kind === "legislative_term_began"),
                    sway_locale: { id: 9, name: "Baltimore", slug: "missing-flag" },
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await waitFor(() => expect(screen.getByText("BAL")).toBeTruthy());
        expect(screen.queryByTestId("feed-locale-flag")).toBeNull();
    });

    it("strips 'FOR the purpose of' clauses from bill titles and omits a pending summary", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-clean",
                    bill: {
                        id: 601,
                        external_id: "CB-26-0601",
                        title: "Urban Tree Canopy - Street Planting FOR the purpose of requiring tree planting along arterial streets.",
                        summary: "Requires Baltimore to plant street trees.",
                        view_count: 11,
                        share_count: 1,
                        summary_ai_unreviewed: false,
                    },
                },
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-pending",
                    bill: {
                        id: 602,
                        external_id: "HB-602",
                        title: "Pending Summary Bill",
                        summary: "Summary pending",
                        view_count: 0,
                        share_count: 0,
                        summary_ai_unreviewed: false,
                    },
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByText("Urban Tree Canopy — Street Planting");
        expect(screen.queryByText(/FOR the purpose of/i)).toBeNull();
        expect(screen.getByTestId("feed-bill-summary-601")).toBeTruthy();
        expect(screen.queryByTestId("feed-bill-summary-602")).toBeNull();
        expect(screen.queryByText("Summary pending")).toBeNull();
    });

    it("renders a Bill of the Month summary as Markdown blocks", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-markdown",
                    bill: {
                        ...(ALL_KIND_ITEMS[0].bill as IFeedBill),
                        id: 603,
                        summary:
                            "## Overview\n\nRequires **Baltimore** to plant trees.\n\n- Street trees\n- Park trees",
                    },
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByTestId("feed-bill-summary-603");
        expect(screen.getByText("Overview")).toBeTruthy();
        expect(screen.getByText("Requires Baltimore to plant trees.")).toBeTruthy();
        expect(screen.getByText("Street trees")).toBeTruthy();
        expect(screen.getByText("Park trees")).toBeTruthy();
        expect(screen.queryByText(/\*\*|##/)).toBeNull();
        expect(screen.queryByText(PARITY_COPY.bill.showMore)).toBeNull();
    });

    it("cuts a long summary with an ellipsis and opens the bill from the more link", async () => {
        const nav = makeNav();
        mockApiGet.mockResolvedValueOnce({
            items: [
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-long",
                    bill: {
                        ...(ALL_KIND_ITEMS[0].bill as IFeedBill),
                        id: 604,
                        summary: `${"Requires stormwater capture. ".repeat(20)}Final sentence.`,
                    },
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={nav} />);

        await screen.findByTestId("feed-bill-summary-604");
        expect(screen.queryByText(/Final sentence/)).toBeNull();
        expect(screen.getByText("…")).toBeTruthy();
        fireEvent.press(screen.getByText(PARITY_COPY.bill.showMore));

        expect(nav.navigate).toHaveBeenCalledWith("BillDetail", { id: 604 });
    });

    it("shows no more link under a short summary", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[0]],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByTestId("feed-bill-summary-101");
        expect(screen.queryByText(PARITY_COPY.bill.showMore)).toBeNull();
        expect(screen.queryByText("…")).toBeNull();
    });

    it("renders no summary for a null summary", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-null",
                    bill: { ...(ALL_KIND_ITEMS[0].bill as IFeedBill), id: 605, summary: null },
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByTestId("feed-bill-card-605");
        expect(screen.queryByTestId("feed-bill-summary-605")).toBeNull();
        expect(screen.queryByText(PARITY_COPY.bill.showMore)).toBeNull();
    });

    it("shows the AI unreviewed notice under a Bill of the Month summary only when summary_ai_unreviewed is true", async () => {
        const botmBill = ALL_KIND_ITEMS[0].bill as IFeedBill;
        mockApiGet.mockResolvedValueOnce({
            items: [
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-unreviewed",
                    bill: { ...botmBill, id: 701, summary_ai_unreviewed: true },
                },
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-reviewed",
                    bill: { ...botmBill, id: 702, summary_ai_unreviewed: false },
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findAllByText("Requires stormwater capture on new waterfront developments.");
        expect(screen.getAllByTestId("ai-unreviewed-notice")).toHaveLength(1);
        expect(screen.getByText(PARITY_COPY.bill.aiUnreviewedNotice)).toBeTruthy();
    });

    it("keeps loading skeleton visible on cold launch while reachability is unresolved, then loads once online", async () => {
        mockReachability = { isOnline: false, isResolved: false };
        mockApiGet.mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[0]],
            feed_cursor: null,
            feed_search: null,
        });

        const nav = makeNav();
        const { rerender } = render(<FeedScreen navigation={nav} />);

        expect(screen.getByTestId("feed-loading")).toBeTruthy();
        expect(screen.queryByTestId("feed-empty")).toBeNull();
        expect(mockApiGet).not.toHaveBeenCalled();

        mockReachability = { isOnline: true, isResolved: true };
        rerender(<FeedScreen navigation={nav} />);

        await screen.findByText("Clean Harbor Act");
        expect(mockApiGet).toHaveBeenCalledTimes(1);
    });

    it("renders offline retry state instead of empty state when reachability resolves offline", async () => {
        mockReachability = { isOnline: false, isResolved: true };

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByTestId("feed-offline");
        expect(screen.queryByText(PARITY_COPY.feed.emptyState)).toBeNull();
        expect(screen.getByText("Reconnect to load your feed.")).toBeTruthy();
    });

    it("renders feed-error instead of stale unfiltered items with a false match count when search fails", async () => {
        jest.useFakeTimers();
        try {
            mockApiGet
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[0]],
                    feed_cursor: null,
                    feed_search: null,
                })
                .mockRejectedValueOnce(new Error("Search request failed"));

            render(<FeedScreen navigation={makeNav()} />);
            await screen.findByText("Clean Harbor Act");

            fireEvent.changeText(screen.getByTestId("feed-search-input"), "Transit");
            await act(async () => {
                jest.advanceTimersByTime(300);
            });

            await screen.findByTestId("feed-error");
            expect(screen.queryByText("Clean Harbor Act")).toBeNull();
            expect(screen.queryByText(PARITY_COPY.feed.searchMatchCount(1, "Transit"))).toBeNull();
        } finally {
            jest.useRealTimers();
        }
    });

    it("refreshes the feed when FeedScreen regains focus after navigating back", async () => {
        mockApiGet
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[0]],
                feed_cursor: null,
                feed_search: null,
            })
            .mockResolvedValueOnce({
                items: [{ ...ALL_KIND_ITEMS[0], user_support: "FOR" }],
                feed_cursor: null,
                feed_search: null,
            });

        render(<FeedScreen navigation={makeNav()} />);
        await screen.findByText(PARITY_COPY.feed.voteLabels.goVote);
        expect(mockApiGet).toHaveBeenCalledTimes(1);

        await act(async () => {
            for (const cb of mockFocusCallbacks) {
                cb();
            }
        });

        await waitFor(() => expect(mockApiGet).toHaveBeenCalledTimes(2));
        await screen.findByText(/You voted/);
    });

    it("navigates to BillDetail when pressing Go vote", async () => {
        const nav = makeNav();
        mockApiGet.mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[0]],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={nav} />);

        const goVoteBtn = await screen.findByText(PARITY_COPY.feed.voteLabels.goVote);
        fireEvent.press(goVoteBtn);

        expect(nav.navigate).toHaveBeenCalledWith("BillDetail", { id: 101 });
    });

    it("triggers native share when pressing Share bill", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[0]],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        const shareBtn = await screen.findByText(PARITY_COPY.bill.shareBill);
        fireEvent.press(shareBtn);

        expect(mockShareBill).toHaveBeenCalledWith({ id: 101, title: "Clean Harbor Act" });
    });

    it("loads the next page with feed_cursor on FlatList onEndReached", async () => {
        mockApiGet
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[0]],
                feed_cursor: "cursor-abc",
                feed_search: null,
            })
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[6]],
                feed_cursor: null,
                feed_search: null,
            });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByText("Clean Harbor Act");
        expect(mockApiGet).toHaveBeenCalledWith("/feed");

        const list = screen.UNSAFE_getByType(FlatList);
        await act(async () => {
            list.props.onEndReached();
        });

        await waitFor(() => expect(mockApiGet).toHaveBeenCalledWith("/feed?feed_cursor=cursor-abc"));
        await screen.findByText(PARITY_COPY.feed.userJoinedSummary);
    });

    it("reloads from the top on pull to refresh", async () => {
        mockApiGet
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[0]],
                feed_cursor: "cursor-abc",
                feed_search: null,
            })
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[6]],
                feed_cursor: null,
                feed_search: null,
            });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByText("Clean Harbor Act");

        const list = screen.UNSAFE_getByType(FlatList);
        await act(async () => {
            list.props.refreshControl.props.onRefresh();
        });

        await waitFor(() => expect(mockApiGet).toHaveBeenCalledTimes(2));
        expect(mockApiGet).toHaveBeenLastCalledWith("/feed");
        await screen.findByText(PARITY_COPY.feed.userJoinedSummary);
    });

    it("shows an inline top error banner with Retry when pull-to-refresh fails while preserving existing items", async () => {
        mockApiGet
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[0]],
                feed_cursor: null,
                feed_search: null,
            })
            .mockRejectedValueOnce(new Error("Refresh failed"))
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[0], ALL_KIND_ITEMS[6]],
                feed_cursor: null,
                feed_search: null,
            });

        render(<FeedScreen navigation={makeNav()} />);
        await screen.findByText("Clean Harbor Act");

        const list = screen.UNSAFE_getByType(FlatList);
        await act(async () => {
            await list.props.refreshControl.props.onRefresh();
        });

        expect(screen.getByTestId("feed-refresh-error")).toBeTruthy();
        expect(screen.getByText("Refresh failed")).toBeTruthy();
        expect(screen.getByText("Clean Harbor Act")).toBeTruthy();
        expect(screen.queryByTestId("feed-error")).toBeNull();

        const retryBtn = screen.getByLabelText(PARITY_COPY.feed.retry);
        expect(retryBtn.props.className).toContain("px-3.5 py-2");
        expect(retryBtn.props.className).toContain("rounded-xl");
        expect(retryBtn.props.className).not.toContain("!rounded-md");
        expect(retryBtn.props.className).not.toContain("!px-3.5");
        fireEvent.press(retryBtn);

        await screen.findByText(PARITY_COPY.feed.userJoinedSummary);
        expect(screen.queryByTestId("feed-refresh-error")).toBeNull();
    });

    it("does not clear a newer generation's loadMore lock when a stale loadMore settles", async () => {
        let resolveStaleLoadMore!: (value: unknown) => void;
        let resolveActiveLoadMore!: (value: unknown) => void;

        mockApiGet
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[0]],
                feed_cursor: "cursor-gen-1",
                feed_search: null,
            })
            .mockImplementationOnce(
                () =>
                    new Promise((resolve) => {
                        resolveStaleLoadMore = resolve;
                    }),
            )
            .mockResolvedValueOnce({
                items: [ALL_KIND_ITEMS[0]],
                feed_cursor: "cursor-gen-2",
                feed_search: null,
            })
            .mockImplementationOnce(
                () =>
                    new Promise((resolve) => {
                        resolveActiveLoadMore = resolve;
                    }),
            );

        render(<FeedScreen navigation={makeNav()} />);
        await screen.findByText("Clean Harbor Act");

        const list = screen.UNSAFE_getByType(FlatList);
        act(() => {
            list.props.onEndReached();
        });
        expect(mockApiGet).toHaveBeenCalledWith("/feed?feed_cursor=cursor-gen-1");

        await act(async () => {
            await list.props.refreshControl.props.onRefresh();
        });
        expect(mockApiGet).toHaveBeenCalledWith("/feed");

        const refreshedList = screen.UNSAFE_getByType(FlatList);
        act(() => {
            refreshedList.props.onEndReached();
        });
        expect(mockApiGet).toHaveBeenCalledWith("/feed?feed_cursor=cursor-gen-2");
        expect(mockApiGet).toHaveBeenCalledTimes(4);

        await act(async () => {
            resolveStaleLoadMore({
                items: [ALL_KIND_ITEMS[5]],
                feed_cursor: null,
                feed_search: null,
            });
        });

        act(() => {
            screen.UNSAFE_getByType(FlatList).props.onEndReached();
        });
        expect(mockApiGet).toHaveBeenCalledTimes(4);

        await act(async () => {
            resolveActiveLoadMore({
                items: [ALL_KIND_ITEMS[6]],
                feed_cursor: null,
                feed_search: null,
            });
        });
        await screen.findByText(PARITY_COPY.feed.userJoinedSummary);
    });

    it("renders empty state when feed returns no items", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByText(PARITY_COPY.feed.emptyState);
    });

    it("renders error state and retries on press", async () => {
        mockApiGet.mockRejectedValueOnce(new Error("Feed unavailable")).mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[6]],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);

        await screen.findByTestId("feed-error");
        fireEvent.press(screen.getByText("Retry"));

        await screen.findByText(PARITY_COPY.feed.userJoinedSummary);
    });

    it("debounces search input into feed_search, drops prior cursor, and shows match count", async () => {
        jest.useFakeTimers();
        try {
            mockApiGet
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[0]],
                    feed_cursor: "cursor-initial",
                    feed_search: null,
                })
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[1]],
                    feed_cursor: "cursor-search-2",
                    feed_search: "Transit",
                    feed_match_count: 45,
                })
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[6]],
                    feed_cursor: null,
                    feed_search: "Transit",
                    feed_match_count: 45,
                });

            render(<FeedScreen navigation={makeNav()} />);
            await screen.findByText("Clean Harbor Act");

            const input = screen.getByTestId("feed-search-input");
            fireEvent.changeText(input, "Transit");

            expect(mockApiGet).toHaveBeenCalledTimes(1);

            await act(async () => {
                jest.advanceTimersByTime(300);
            });

            await waitFor(() => expect(mockApiGet).toHaveBeenCalledWith("/feed?feed_search=Transit"));
            await screen.findByText(PARITY_COPY.feed.searchMatchCount(45, "Transit"));

            const list = screen.UNSAFE_getByType(FlatList);
            await act(async () => {
                list.props.onEndReached();
            });

            await waitFor(() =>
                expect(mockApiGet).toHaveBeenCalledWith("/feed?feed_search=Transit&feed_cursor=cursor-search-2"),
            );
            await act(async () => {});
            expect(screen.getByText(PARITY_COPY.feed.searchMatchCount(45, "Transit"))).toBeTruthy();
        } finally {
            jest.useRealTimers();
        }
    });

    it("clears search and restores the full feed", async () => {
        jest.useFakeTimers();
        try {
            mockApiGet
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[0]],
                    feed_cursor: null,
                    feed_search: null,
                })
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[1]],
                    feed_cursor: null,
                    feed_search: "Transit",
                })
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[0]],
                    feed_cursor: null,
                    feed_search: null,
                });

            render(<FeedScreen navigation={makeNav()} />);
            await screen.findByText("Clean Harbor Act");

            fireEvent.changeText(screen.getByTestId("feed-search-input"), "Transit");
            await act(async () => {
                jest.advanceTimersByTime(300);
            });
            await screen.findByText("Transit Funding Expansion");

            fireEvent.press(screen.getByTestId("feed-search-clear"));

            await waitFor(() => expect(mockApiGet).toHaveBeenLastCalledWith("/feed"));
            await screen.findByText("Clean Harbor Act");
        } finally {
            jest.useRealTimers();
        }
    });

    it("renders no-match copy with 44pt all bills link when search returns no items", async () => {
        jest.useFakeTimers();
        try {
            const parentNavigate = jest.fn();
            mockGetParent.mockReturnValue({ navigate: parentNavigate });
            mockApiGet
                .mockResolvedValueOnce({
                    items: [ALL_KIND_ITEMS[0]],
                    feed_cursor: null,
                    feed_search: null,
                })
                .mockResolvedValueOnce({
                    items: [],
                    feed_cursor: null,
                    feed_search: "Nonexistent",
                });

            render(<FeedScreen navigation={makeNav()} />);
            await screen.findByText("Clean Harbor Act");

            fireEvent.changeText(screen.getByTestId("feed-search-input"), "Nonexistent");
            await act(async () => {
                jest.advanceTimersByTime(300);
            });

            await screen.findByText(PARITY_COPY.feed.searchNoMatches("Nonexistent"));
            const allBillsLink = screen.getByLabelText(PARITY_COPY.feed.searchBrowseLink);
            expect(allBillsLink).toBeTruthy();
            fireEvent.press(screen.getByText(PARITY_COPY.feed.searchBrowseLink));
            expect(parentNavigate).toHaveBeenCalledWith("Bills", { screen: "BillsList", pop: true });
        } finally {
            jest.useRealTimers();
        }
    });

    it("navigates to LegislatorsList on parent drawer when pressing See your representatives", async () => {
        const parentNavigate = jest.fn();
        mockGetParent.mockReturnValue({ navigate: parentNavigate });
        mockApiGet.mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[5]],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);
        const repsBtn = await screen.findByText(PARITY_COPY.feed.seeYourRepresentatives);
        fireEvent.press(repsBtn);

        expect(parentNavigate).toHaveBeenCalledWith("Legislators", { screen: "LegislatorsList", pop: true });
    });

    it.each([null, "FOR"])("keeps the share icon and label centered in one row with support %s", async (support) => {
        mockApiGet.mockResolvedValueOnce({
            items: [{ ...ALL_KIND_ITEMS[0], user_support: support }],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);
        const button = await screen.findByTestId("feed-share-bill-101");
        const row = within(button).getByTestId("feed-share-bill-content-101");
        const label = within(row).getByText(PARITY_COPY.bill.shareBill);
        expect(within(row).getByTestId("lucide-share2")).toBeTruthy();
        expect(row).toHaveStyle({ flexDirection: "row", alignItems: "center", justifyContent: "center" });
        expect(label).toHaveProp("numberOfLines", 1);
    });

    it("sizes Go vote and Share bill identically when paired on a feed item", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[0]],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);
        const goVote = await screen.findByTestId("feed-go-vote-101");
        const shareBill = screen.getByTestId("feed-share-bill-101");

        expect(goVote.props.className).toContain("px-4 py-2");
        expect(shareBill.props.className).toContain("px-4 py-2");
        expect(goVote.props.style).toEqual(
            expect.arrayContaining([
                expect.objectContaining({ minHeight: 44 }),
                expect.objectContaining({ flex: 1, minWidth: 120 }),
            ]),
        );
        expect(shareBill.props.style).toEqual(
            expect.arrayContaining([
                expect.objectContaining({ minHeight: 44 }),
                expect.objectContaining({ flex: 1, minWidth: 120 }),
            ]),
        );
    });

    it("highlights You voted For and You voted Against as distinct status badges", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [
                { ...ALL_KIND_ITEMS[0], key: "botm-for", user_support: "FOR" },
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-against",
                    bill: { ...(ALL_KIND_ITEMS[0].bill as IFeedBill), id: 902 },
                    user_support: "AGAINST",
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);
        const forBadge = await screen.findByTestId("feed-user-vote-101");
        const againstBadge = screen.getByTestId("feed-user-vote-902");

        expect(forBadge.props.accessibilityRole).toBe("text");
        expect(forBadge.props.style).toEqual(
            expect.objectContaining({ borderWidth: 1, borderColor: "#1f7a45", backgroundColor: "#f2faf5" }),
        );
        expect(within(forBadge).getByTestId("lucide-check")).toBeTruthy();
        expect(within(forBadge).getByText("You voted For")).toBeTruthy();

        expect(againstBadge.props.accessibilityRole).toBe("text");
        expect(againstBadge.props.style).toEqual(
            expect.objectContaining({ borderWidth: 1, borderColor: "#c62b38", backgroundColor: "#fdf2f3" }),
        );
        expect(within(againstBadge).getByTestId("lucide-x")).toBeTruthy();
        const againstLabel = within(againstBadge).getByText("You voted Against");
        expect(againstLabel).toBeTruthy();
        expect(againstLabel.props.style).toEqual(expect.objectContaining({ color: "#c62b38" }));
    });

    it("renders You voted Against badge with high-contrast surface and text in dark mode", async () => {
        mockColorScheme = "dark";
        mockApiGet.mockResolvedValueOnce({
            items: [
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-against-dark",
                    bill: { ...(ALL_KIND_ITEMS[0].bill as IFeedBill), id: 903 },
                    user_support: "AGAINST",
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);
        const againstBadge = await screen.findByTestId("feed-user-vote-903");
        expect(againstBadge.props.style).toEqual(
            expect.objectContaining({ borderWidth: 1, borderColor: "#f08d94", backgroundColor: "#2d1619" }),
        );
        const againstLabel = within(againstBadge).getByText("You voted Against");
        expect(againstLabel.props.style).toEqual(expect.objectContaining({ color: "#f08d94" }));

        const relLum = (hex: string) => {
            const [r, g, b] = [1, 3, 5].map((i) => {
                const c = parseInt(hex.slice(i, i + 2), 16) / 255;
                return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
            });
            return 0.2126 * r + 0.7152 * g + 0.0722 * b;
        };
        const l1 = relLum("#f08d94");
        const l2 = relLum("#2d1619");
        const contrast = (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
        expect(contrast).toBeGreaterThanOrEqual(4.5);
    });

    it("caps Dynamic Type scaling and shrinks paired Go vote and Share bill labels on one line", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [ALL_KIND_ITEMS[0]],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);
        const goVoteLabel = await screen.findByText(PARITY_COPY.feed.voteLabels.goVote);
        const shareBillLabel = screen.getByText(PARITY_COPY.bill.shareBill);

        for (const labelNode of [goVoteLabel, shareBillLabel]) {
            expect(labelNode.props.maxFontSizeMultiplier).toBe(1.3);
            expect(labelNode.props.numberOfLines).toBe(1);
            expect(labelNode.props.adjustsFontSizeToFit).toBe(true);
            expect(labelNode.props.minimumFontScale).toBe(0.75);
            expect(labelNode.props.style).toEqual(expect.objectContaining({ flexShrink: 1 }));
        }
    });

    it("caps Dynamic Type overflow on user vote status badges with maxWidth and flexShrink", async () => {
        mockApiGet.mockResolvedValueOnce({
            items: [
                { ...ALL_KIND_ITEMS[0], key: "botm-for", user_support: "FOR" },
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-against",
                    bill: { ...(ALL_KIND_ITEMS[0].bill as IFeedBill), id: 902 },
                    user_support: "AGAINST",
                },
                {
                    ...ALL_KIND_ITEMS[0],
                    key: "botm-abstain",
                    bill: { ...(ALL_KIND_ITEMS[0].bill as IFeedBill), id: 904 },
                    user_support: "ABSTAIN",
                },
            ],
            feed_cursor: null,
            feed_search: null,
        });

        render(<FeedScreen navigation={makeNav()} />);
        const forBadge = await screen.findByTestId("feed-user-vote-101");
        const againstBadge = screen.getByTestId("feed-user-vote-902");
        const abstainBadge = screen.getByTestId("feed-user-vote-904");

        for (const [badge, text] of [
            [forBadge, "You voted For"],
            [againstBadge, "You voted Against"],
            [abstainBadge, PARITY_COPY.feed.voteLabels.youAbstained],
        ] as const) {
            expect(badge.props.style).toEqual(expect.objectContaining({ maxWidth: "100%" }));
            expect(within(badge).getByText(text).props.style).toEqual(expect.objectContaining({ flexShrink: 1 }));
        }
    });
});
