import { act, cleanup, fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { sway } from "sway";

import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";

interface IVisitOptions {
    only?: string[];
    preserveState?: boolean;
    onStart?: () => void;
    onCancel?: () => void;
    onFinish?: () => void;
    onNetworkError?: () => void;
}

interface IPollRequest {
    only?: string[];
    onBefore?: () => boolean;
    onCancelToken?: (token: { cancel: () => void }) => void;
    onFinish?: () => void;
}

const routerGetMock = vi.fn<(url: string, data: object, options: IVisitOptions) => void>();
const pollMock =
    vi.fn<(interval: number, request: IPollRequest | (() => IPollRequest), options: { background?: string }) => void>();

vi.mock("@inertiajs/react", () => ({
    Link: ({ href, children }: React.ComponentProps<"a">) => <a href={href}>{children}</a>,
    usePage: () => ({
        props: {
            user: null,
            sway_locale: { id: 1, name: "baltimore-maryland-united_states" },
            sway_locales: [
                { id: 1, name: "baltimore-maryland-united_states" },
                { id: 2, name: "maryland-maryland-united_states" },
            ],
            sway_locale_options: [
                { value: 1, label: "Baltimore" },
                { value: 2, label: "Maryland" },
            ],
        },
    }),
    usePoll: function usePoll(
        interval: number,
        request: IPollRequest | (() => IPollRequest),
        options: { background?: string },
    ) {
        pollMock(interval, request, options);
    },
    router: {
        get: (url: string, data: object, options: IVisitOptions) => routerGetMock(url, data, options),
        on: (name: string, callback: EventListener) => {
            document.addEventListener(`inertia:${name}`, callback);
            return () => document.removeEventListener(`inertia:${name}`, callback);
        },
    },
}));

vi.mock("app/frontend/components/organizations/OrganizationCard", () => ({
    default: ({
        organization,
        swayLocaleLabel,
    }: {
        organization: sway.IPublicOrganization;
        swayLocaleLabel?: string;
    }) => (
        <div data-testid="public-organization-card">
            <span>{organization.name}</span>
            <span>{swayLocaleLabel}</span>
        </div>
    ),
}));

import Organizations from "app/frontend/pages/Organizations";
import MembershipCard from "app/frontend/components/organizations/MembershipCard";
import { isQueryParamCleared, stripClearedQueryParams } from "app/frontend/sway_utils/queryParamClearedSignal";

afterEach(() => {
    cleanup();
    routerGetMock.mockClear();
    pollMock.mockClear();
    vi.useRealTimers();
    window.history.replaceState({}, "", "/");
});

const appliedFilters = { locale_id: "1", sway_locale_id: "1", org_search: null };

const housingCoalition = {
    id: 10,
    name: "Housing Coalition",
    sway_locale_id: 1,
} as sway.IPublicOrganization;

it("labels a global organization on the membership card", () => {
    const membership: sway.IOrganizationMembership = {
        id: 25,
        user_id: 5,
        role: "admin",
        organization: { id: 10, name: "Housing Coalition", sway_locale_id: null },
    };
    render(<MembershipCard membership={membership} />);

    expect(screen.getByText("Global")).toBeInTheDocument();
});

describe("Organizations — locale picker", () => {
    it("labels the global organization in a locale's directory", () => {
        const globalOrganization = { ...housingCoalition, sway_locale_id: null };
        render(<Organizations organizations={[globalOrganization]} applied_filters={appliedFilters} />);

        expect(screen.getByText("Global")).toBeInTheDocument();
    });

    it("shows the current locale in the picker", () => {
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        const picker = screen.getByLabelText("Locale") as HTMLSelectElement;
        expect(picker.value).toBe("1");
    });

    it("uses the applied locale for the picker and empty copy on a legacy URL", () => {
        window.history.replaceState({}, "", "/public/organizations?locale_id=2");
        render(
            <Organizations
                organizations={[]}
                applied_filters={{ ...appliedFilters, locale_id: "2", sway_locale_id: "2" }}
            />,
        );

        expect(screen.getByLabelText("Locale")).toHaveValue("2");
        expect(screen.getByTestId("public-organizations-empty")).toHaveTextContent(
            PARITY_COPY.orgs.noneFound("Maryland, United States"),
        );
    });

    it("shows a generic selection when the applied locale is outside the picker options", () => {
        render(
            <Organizations
                organizations={[]}
                applied_filters={{ ...appliedFilters, locale_id: "99", sway_locale_id: "99" }}
            />,
        );

        const picker = screen.getByLabelText("Locale");
        const unlistedOption = screen.getByRole("option", { name: "Locale outside your list" });
        expect(picker).toHaveValue("99");
        expect(unlistedOption).toBeDisabled();
        expect(screen.getByTestId("public-organizations-empty")).toHaveTextContent(
            PARITY_COPY.orgs.noneFound("this locale"),
        );

        fireEvent.change(picker, { target: { value: "2" } });
        expect(routerGetMock.mock.calls[0][0]).toBe("/?sway_locale_id=2");
    });

    it("switches locale through the shared locale switch", () => {
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        fireEvent.change(screen.getByLabelText("Locale"), { target: { value: "2" } });

        expect(routerGetMock.mock.calls[0][0]).toBe("/?sway_locale_id=2");
    });

    it("says no organizations were found for the selected locale when the list is empty", () => {
        render(<Organizations organizations={[]} applied_filters={appliedFilters} />);

        expect(screen.getByTestId("public-organizations-empty").textContent).toBe(
            PARITY_COPY.orgs.noneFound("Baltimore, Maryland, United States"),
        );
    });
});

describe("Organizations — name search", () => {
    const lastNavigation = () => {
        expect(routerGetMock).toHaveBeenCalledTimes(1);
        const [url, , options] = routerGetMock.mock.calls[0];
        return { url, params: new URLSearchParams(url.split("?")[1] ?? ""), options };
    };

    it.each([
        ["transit", "transit"],
        [null, ""],
    ])("starts from the server's applied search %s when the address has duplicate terms", (applied, expected) => {
        window.history.replaceState(
            {},
            "",
            `/public/organizations?sway_locale_id=1&org_search=hous&org_search=${expected}`,
        );
        render(
            <Organizations
                organizations={[housingCoalition]}
                applied_filters={{ ...appliedFilters, org_search: applied }}
            />,
        );

        expect(screen.getByLabelText("Search organizations")).toHaveValue(expected);
    });

    it("cancels a delayed directory poll during a search visit and permits polling after cancellation", () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        const [interval, request, options] = pollMock.mock.calls[0];
        const pollRequest = () => (typeof request === "function" ? request() : request);
        expect(interval).toBe(15000);
        expect(options.background).toBe("pause");

        const delayedPoll = pollRequest();
        expect(delayedPoll.only).toContain("organizations");
        expect(delayedPoll.only).toContain("applied_filters");
        expect(delayedPoll.onBefore?.()).not.toBe(false);
        const cancel = vi.fn<() => void>();
        delayedPoll.onCancelToken?.({ cancel });

        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: "hous" } });
        vi.advanceTimersByTime(400);
        const { url } = lastNavigation();
        const visit = { id: "search", method: "get", async: false, url: new URL(url, window.location.origin) };
        document.dispatchEvent(new CustomEvent("inertia:start", { detail: { visit } }));

        expect(cancel).toHaveBeenCalledTimes(1);
        expect(pollRequest().onBefore?.()).toBe(false);

        document.dispatchEvent(new CustomEvent("inertia:finish", { detail: { visit: { ...visit, cancelled: true } } }));

        expect(pollRequest().onBefore?.()).toBe(true);
    });

    it.each([
        ["post", "/organization_follows"],
        ["get", "/public/organizations/10"],
    ])("drops a queued search before a foreground %s visit", async (method, path) => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1&org_search=hous");
        render(
            <Organizations
                organizations={[housingCoalition]}
                applied_filters={{ ...appliedFilters, org_search: "hous" }}
            />,
        );

        const search = screen.getByLabelText("Search organizations");
        fireEvent.change(search, { target: { value: "transit" } });
        const prefetch = {
            method: "get",
            prefetch: true,
            url: new URL("/public/organizations/10", window.location.origin),
        };
        document.dispatchEvent(new CustomEvent("inertia:before", { detail: { visit: prefetch } }));
        expect(search).toHaveValue("transit");

        const visit = { id: "foreground", method, async: false, url: new URL(path, window.location.origin) };
        act(() => {
            document.dispatchEvent(new CustomEvent("inertia:before", { detail: { visit } }));
        });
        await act(async () => {
            vi.advanceTimersByTime(400);
        });

        expect(routerGetMock).not.toHaveBeenCalled();
        expect(search).toHaveValue("hous");
    });

    it.each([
        ["post", "/organization_follows"],
        ["delete", "/organization_follows/4"],
        ["patch", "/organization_follows/4"],
        ["put", "/organization_follows/4"],
    ])("holds new search input until a foreground %s visit finishes", async (method, path) => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        const visit = { id: "tracking", method, async: false, url: new URL(path, window.location.origin) };
        act(() => {
            document.dispatchEvent(new CustomEvent("inertia:start", { detail: { visit } }));
        });
        const search = screen.getByLabelText("Search organizations");
        fireEvent.change(search, { target: { value: "hous" } });
        vi.advanceTimersByTime(400);

        expect(routerGetMock).not.toHaveBeenCalled();
        expect(search).toHaveValue("hous");
        expect(screen.getByLabelText("Locale")).toBeDisabled();

        act(() => {
            document.dispatchEvent(new CustomEvent("inertia:finish", { detail: { visit } }));
        });
        await act(async () => {
            vi.advanceTimersByTime(400);
        });

        expect(lastNavigation().url).toBe("/public/organizations?sway_locale_id=1&org_search=hous");
        expect(screen.getByLabelText("Locale")).toBeEnabled();
    });

    it("carries a pending search into the locale visit without a second visit", () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: " hous " } });
        fireEvent.change(screen.getByLabelText("Locale"), { target: { value: "2" } });
        vi.advanceTimersByTime(400);

        const { params } = lastNavigation();
        expect(params.get("sway_locale_id")).toBe("2");
        expect(params.get("org_search")).toBe("hous");
    });

    it("carries a pending clear into the locale visit", () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1&org_search=hous");
        render(
            <Organizations
                organizations={[housingCoalition]}
                applied_filters={{ ...appliedFilters, org_search: "hous" }}
            />,
        );

        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: "" } });
        fireEvent.change(screen.getByLabelText("Locale"), { target: { value: "2" } });
        vi.advanceTimersByTime(400);

        const { url, params } = lastNavigation();
        expect(isQueryParamCleared(params, "org_search")).toBe(true);
        expect(stripClearedQueryParams(url)).toBe("/public/organizations?sway_locale_id=2");
    });

    it.each([false, true])(
        "reconciles the draft after a locale network error with newer typing %s",
        async (hasNewerDraft) => {
            vi.useFakeTimers();
            window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
            render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

            const search = screen.getByLabelText("Search organizations");
            fireEvent.change(search, { target: { value: "hous" } });
            fireEvent.change(screen.getByLabelText("Locale"), { target: { value: "2" } });
            const { options, params } = lastNavigation();
            expect(params.get("org_search")).toBe("hous");
            act(() => options.onStart?.());
            if (hasNewerDraft) fireEvent.change(search, { target: { value: "transit" } });

            act(() => {
                options.onNetworkError?.();
                options.onFinish?.();
            });
            await act(async () => {
                vi.advanceTimersByTime(400);
            });

            expect(search).toHaveValue(hasNewerDraft ? "transit" : "");
            expect(routerGetMock).toHaveBeenCalledTimes(hasNewerDraft ? 2 : 1);
            expect(routerGetMock.mock.calls[1]?.[0]).toBe(
                hasNewerDraft ? "/public/organizations?sway_locale_id=1&org_search=transit" : undefined,
            );
        },
    );

    it("sends a draft after the locale switch and restores the applied search if that search is cancelled", async () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
        const { rerender } = render(
            <Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />,
        );

        fireEvent.change(screen.getByLabelText("Locale"), { target: { value: "2" } });
        const { url, options } = lastNavigation();
        act(() => options.onStart?.());
        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: "hous" } });
        await act(async () => {
            vi.advanceTimersByTime(400);
        });

        expect(routerGetMock).toHaveBeenCalledTimes(1);
        expect(options.preserveState).toBe(true);
        expect(screen.getByLabelText("Search organizations")).toHaveValue("hous");

        window.history.replaceState({}, "", url);
        act(() => options.onFinish?.());
        await act(async () => {
            vi.advanceTimersByTime(400);
        });

        expect(routerGetMock).toHaveBeenCalledTimes(2);
        const [searchUrl, , searchOptions] = routerGetMock.mock.calls[1];
        expect(searchUrl).toBe("/public/organizations?sway_locale_id=2&org_search=hous");

        act(() => searchOptions.onCancel?.());
        rerender(
            <Organizations
                organizations={[housingCoalition]}
                applied_filters={{ ...appliedFilters, locale_id: "2", sway_locale_id: "2" }}
                user_follows={{ 10: 4 }}
            />,
        );

        expect(screen.getByLabelText("Search organizations")).toHaveValue("");
    });

    it("restores the applied search when its visit fails on the network", () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1&org_search=hous");
        render(
            <Organizations
                organizations={[housingCoalition]}
                applied_filters={{ ...appliedFilters, org_search: "hous" }}
            />,
        );

        const search = screen.getByLabelText("Search organizations");
        fireEvent.change(search, { target: { value: "transit" } });
        vi.advanceTimersByTime(400);
        const { options } = lastNavigation();

        act(() => options.onNetworkError?.());

        expect(search).toHaveValue("hous");
    });

    it.each(["onCancel", "onNetworkError"] as const)("keeps newer input when a search receives %s", (failure) => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        const search = screen.getByLabelText("Search organizations");
        fireEvent.change(search, { target: { value: "hous" } });
        vi.advanceTimersByTime(400);
        const { options } = lastNavigation();

        fireEvent.change(search, { target: { value: "transit" } });
        act(() => options[failure]?.());
        vi.advanceTimersByTime(400);

        expect(search).toHaveValue("transit");
        expect(routerGetMock.mock.calls[1][0]).toBe("/public/organizations?sway_locale_id=1&org_search=transit");
    });

    it("keeps the search text when a locale visit takes over the draft", () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        const search = screen.getByLabelText("Search organizations");
        fireEvent.change(search, { target: { value: "hous" } });
        vi.advanceTimersByTime(400);
        const { options } = lastNavigation();

        routerGetMock.mockImplementationOnce((_url, _data, nextOptions) => {
            options.onCancel?.();
            nextOptions.onStart?.();
        });
        fireEvent.change(screen.getByLabelText("Locale"), { target: { value: "2" } });

        expect(search).toHaveValue("hous");
        expect(routerGetMock.mock.calls[1][0]).toBe("/public/organizations?sway_locale_id=2&org_search=hous");
    });

    it.each(["before", "during"])(
        "restores the committed search when a same-page visit cancels a switch with a draft typed %s it",
        async (timing) => {
            vi.useFakeTimers();
            window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1&org_search=hous");
            const filters = { ...appliedFilters, org_search: "hous" };
            const { rerender } = render(<Organizations organizations={[housingCoalition]} applied_filters={filters} />);

            const search = screen.getByLabelText("Search organizations");
            if (timing === "before") fireEvent.change(search, { target: { value: "transit" } });
            fireEvent.change(screen.getByLabelText("Locale"), { target: { value: "2" } });
            const { options } = lastNavigation();
            act(() => options.onStart?.());
            if (timing === "during") fireEvent.change(search, { target: { value: "transit" } });

            act(() => {
                const visit = {
                    method: "post",
                    async: false,
                    url: new URL("/organization_follows", window.location.origin),
                };
                document.dispatchEvent(new CustomEvent("inertia:before", { detail: { visit } }));
                options.onCancel?.();
                options.onFinish?.();
            });
            rerender(
                <Organizations organizations={[housingCoalition]} applied_filters={filters} user_follows={{ 10: 4 }} />,
            );
            await act(async () => {
                vi.advanceTimersByTime(400);
            });

            expect(routerGetMock).toHaveBeenCalledTimes(1);
            expect(search).toHaveValue("hous");
        },
    );

    it("keeps the search draft for a second locale visit that cancels the first", async () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=1");
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        const picker = screen.getByLabelText("Locale");
        const search = screen.getByLabelText("Search organizations");
        fireEvent.change(picker, { target: { value: "2" } });
        const { options } = lastNavigation();
        act(() => options.onStart?.());
        fireEvent.change(search, { target: { value: "hous" } });

        routerGetMock.mockImplementationOnce((_url, _data, nextOptions) => {
            options.onCancel?.();
            options.onFinish?.();
            nextOptions.onStart?.();
        });
        fireEvent.change(picker, { target: { value: "1" } });
        await act(async () => {
            vi.advanceTimersByTime(400);
        });

        expect(routerGetMock).toHaveBeenCalledTimes(2);
        expect(routerGetMock.mock.calls[1][0]).toBe("/public/organizations?sway_locale_id=1&org_search=hous");
        expect(search).toHaveValue("hous");
    });

    it("writes org_search to the address after a pause, keeps the locale and reloads only the list props", () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=2");
        render(<Organizations organizations={[housingCoalition]} applied_filters={appliedFilters} />);

        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: "hous" } });
        expect(routerGetMock).not.toHaveBeenCalled();
        vi.advanceTimersByTime(400);

        const { params, options } = lastNavigation();
        expect(params.get("org_search")).toBe("hous");
        expect(params.get("sway_locale_id")).toBe("2");
        expect(options.only).toContain("organizations");
        expect(options.only).toContain("applied_filters");
    });

    it.each([
        ["", null, "hous", { org_search: "hous", sway_locale_id: "2" }],
        [
            "?sway_locale_id=&locale_id=&following=1",
            null,
            "hous",
            { following: "1", org_search: "hous", sway_locale_id: "2" },
        ],
        ["?org_search=hous&following=1", "hous", "", { following: "1", sway_locale_id: "2" }],
        [
            "?sway_locale_id=&locale_id=1&following=1",
            null,
            "hous",
            { following: "1", locale_id: "1", org_search: "hous" },
        ],
    ] as const)("keeps the directory locale in the search address from %s", (query, committed, draft, expected) => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", `/public/organizations${query}`);
        render(
            <Organizations
                organizations={[housingCoalition]}
                applied_filters={{ locale_id: "2", sway_locale_id: "2", org_search: committed }}
            />,
        );

        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: draft } });
        vi.advanceTimersByTime(400);

        const { url } = lastNavigation();
        const destination = new URL(stripClearedQueryParams(url), window.location.origin);
        expect(Object.fromEntries(destination.searchParams)).toEqual(expected);
    });

    it("clearing the box removes org_search and keeps the locale", () => {
        vi.useFakeTimers();
        window.history.replaceState({}, "", "/public/organizations?sway_locale_id=2&org_search=hous");
        render(
            <Organizations
                organizations={[housingCoalition]}
                applied_filters={{ ...appliedFilters, org_search: "hous" }}
            />,
        );

        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: "" } });
        vi.advanceTimersByTime(400);

        const { url, params } = lastNavigation();
        expect(isQueryParamCleared(params, "org_search")).toBe(true);
        expect(stripClearedQueryParams(url)).toBe("/public/organizations?sway_locale_id=2");
    });

    it("says nothing matched the search instead of the empty-locale message", () => {
        render(<Organizations organizations={[]} applied_filters={{ ...appliedFilters, org_search: "zzz" }} />);

        expect(screen.getByTestId("public-organizations-empty").textContent).toBe('No organizations match "zzz".');
    });

    it("announces applied search results in a persistent status after the initial render", () => {
        vi.useFakeTimers();
        const directory = (org_search: string | null, organizations: sway.IPublicOrganization[]) => (
            <Organizations organizations={organizations} applied_filters={{ ...appliedFilters, org_search }} />
        );
        const { rerender } = render(directory("coalition", [housingCoalition]));
        const status = screen.getByRole("status");
        expect(status).toHaveAttribute("aria-live", "polite");
        expect(status).toBeEmptyDOMElement();

        fireEvent.change(screen.getByLabelText("Search organizations"), { target: { value: "hous" } });
        expect(status).toBeEmptyDOMElement();

        rerender(directory("hous", [housingCoalition]));
        expect(status).toHaveTextContent('1 organization shown in Baltimore, Maryland, United States for "hous".');

        rerender(directory("zzz", []));
        expect(status).toHaveTextContent('No organizations match "zzz".');

        rerender(directory(null, [housingCoalition]));
        expect(screen.getByRole("status")).toBe(status);
        expect(status).toHaveTextContent("Search cleared. 1 organization shown in Baltimore, Maryland, United States.");

        rerender(directory(null, []));
        expect(status).toBeEmptyDOMElement();
    });

    it.each([
        [null, [housingCoalition], "1 organization shown in Maryland, United States."],
        ["hous", [housingCoalition], '1 organization shown in Maryland, United States for "hous".'],
        [null, [], PARITY_COPY.orgs.noneFound("Maryland, United States")],
        ["zzz", [], 'Maryland, United States. No organizations match "zzz".'],
    ] as const)(
        "announces the applied locale with search %s and unchanged result count",
        (org_search, rows, message) => {
            const directory = (id: string) => (
                <Organizations
                    organizations={[...rows]}
                    applied_filters={{ locale_id: id, sway_locale_id: id, org_search }}
                />
            );
            const { rerender } = render(directory("1"));
            const status = screen.getByRole("status");
            expect(status).toBeEmptyDOMElement();

            const picker = screen.getByLabelText("Locale");
            picker.focus();
            fireEvent.change(picker, { target: { value: "2" } });
            const { options } = lastNavigation();
            act(() => options.onStart?.());
            expect(status).toBeEmptyDOMElement();

            rerender(directory("2"));
            expect(picker).toHaveFocus();
            expect(status).toHaveTextContent(message);
        },
    );
});
