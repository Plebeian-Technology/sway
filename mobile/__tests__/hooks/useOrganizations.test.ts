const mockGet = jest.fn();
jest.mock("../../src/api/client", () => ({
    apiClient: { get: (...args: unknown[]) => mockGet(...args) },
}));

import { act, renderHook, waitFor } from "@testing-library/react-native";
import { ApiRequestError } from "../../src/api/errors";
import { useOrganizations, type OrganizationsPayload } from "../../src/hooks/useOrganizations";

interface Deferred<T> {
    promise: Promise<T>;
    resolve: (value: T) => void;
    reject: (reason: unknown) => void;
}

function deferred<T>(): Deferred<T> {
    let resolve!: (value: T) => void;
    let reject!: (reason: unknown) => void;
    const promise = new Promise<T>((res, rej) => {
        resolve = res;
        reject = rej;
    });
    return { promise, resolve, reject };
}

function signalOf(callIndex: number): AbortSignal {
    return (mockGet.mock.calls[callIndex][1] as { signal: AbortSignal }).signal;
}

const makePayload = (orgId: number, name: string, localeId?: number): OrganizationsPayload => ({
    organizations: [{ id: orgId, name, sway_locale_id: localeId, managed_on_sway: true }],
    applied_filters: { locale_id: localeId != null ? String(localeId) : null },
});

describe("useOrganizations", () => {
    beforeEach(() => {
        mockGet.mockReset();
    });

    test("fetches /public/organizations with signal and without sway_locale_id when omitted", async () => {
        const payload = makePayload(1, "All Orgs");
        mockGet.mockResolvedValueOnce(payload);

        const { result } = renderHook(() => useOrganizations());
        await waitFor(() => expect(result.current.loading).toBe(false));

        expect(mockGet).toHaveBeenCalledWith("/public/organizations", { signal: expect.any(AbortSignal) });
        expect(result.current.data).toEqual(payload);
        expect(result.current.error).toBeNull();
        expect(result.current.isOnline).toBe(true);
    });

    test("scopes query string to sway_locale_id when swayLocaleId is provided", async () => {
        const payload = makePayload(2, "Maryland Org", 2);
        mockGet.mockResolvedValueOnce(payload);

        const { result } = renderHook(() => useOrganizations({ swayLocaleId: 2 }));
        await waitFor(() => expect(result.current.loading).toBe(false));

        expect(mockGet).toHaveBeenCalledWith("/public/organizations?sway_locale_id=2", {
            signal: expect.any(AbortSignal),
        });
        expect(result.current.data).toEqual(payload);
    });

    test("sets error and marks offline when request fails", async () => {
        mockGet.mockRejectedValueOnce(new Error("network down"));

        const { result } = renderHook(() => useOrganizations({ swayLocaleId: 1 }));
        await waitFor(() => expect(result.current.loading).toBe(false));

        expect(result.current.error?.message).toBe("network down");
        expect(result.current.isOnline).toBe(false);
    });

    test("does not treat an aborted request as an error or offline state", async () => {
        mockGet.mockRejectedValueOnce(new ApiRequestError("aborted", "request aborted by caller"));

        const { result } = renderHook(() => useOrganizations({ swayLocaleId: 1 }));
        await act(async () => {
            await Promise.resolve();
        });

        expect(result.current.error).toBeNull();
        expect(result.current.isOnline).toBe(true);
    });

    test("an older slow locale response cannot overwrite a newer locale response", async () => {
        const slowLocale1 = deferred<OrganizationsPayload>();
        const fastLocale2 = deferred<OrganizationsPayload>();
        mockGet.mockReturnValueOnce(slowLocale1.promise).mockReturnValueOnce(fastLocale2.promise);

        const { result, rerender } = renderHook((props: { swayLocaleId: number }) => useOrganizations(props), {
            initialProps: { swayLocaleId: 1 },
        });

        rerender({ swayLocaleId: 2 });
        expect(signalOf(0).aborted).toBe(true);
        expect(signalOf(1).aborted).toBe(false);

        const locale2Payload = makePayload(20, "Maryland Org", 2);
        await act(async () => {
            fastLocale2.resolve(locale2Payload);
            await fastLocale2.promise;
        });

        expect(result.current.loading).toBe(false);
        expect(result.current.data).toEqual(locale2Payload);

        await act(async () => {
            slowLocale1.resolve(makePayload(10, "Stale Baltimore Org", 1));
            await slowLocale1.promise;
        });

        expect(result.current.data).toEqual(locale2Payload);
        expect(result.current.error).toBeNull();
        expect(result.current.isOnline).toBe(true);
        expect(result.current.loading).toBe(false);
    });

    test("a superseded refresh cannot clear loading or set error for a newer in-flight refresh", async () => {
        const first = deferred<OrganizationsPayload>();
        const second = deferred<OrganizationsPayload>();
        mockGet.mockReturnValueOnce(first.promise).mockReturnValueOnce(second.promise);

        const { result } = renderHook(() => useOrganizations({ swayLocaleId: 1 }));

        let secondRefresh!: Promise<void>;
        act(() => {
            secondRefresh = result.current.refresh();
        });
        expect(signalOf(0).aborted).toBe(true);

        await act(async () => {
            first.reject(new Error("stale failure"));
            await Promise.resolve();
        });
        expect(result.current.loading).toBe(true);
        expect(result.current.error).toBeNull();
        expect(result.current.isOnline).toBe(true);

        const freshPayload = makePayload(11, "Fresh Org", 1);
        await act(async () => {
            second.resolve(freshPayload);
            await secondRefresh;
        });

        expect(result.current.loading).toBe(false);
        expect(result.current.data).toEqual(freshPayload);
        expect(result.current.error).toBeNull();
        expect(result.current.isOnline).toBe(true);
    });

    test("unmounting aborts the in-flight request and ignores late resolution", async () => {
        const pending = deferred<OrganizationsPayload>();
        mockGet.mockReturnValueOnce(pending.promise);

        const { unmount } = renderHook(() => useOrganizations({ swayLocaleId: 1 }));
        unmount();

        expect(signalOf(0).aborted).toBe(true);

        await act(async () => {
            pending.resolve(makePayload(1, "Late Org", 1));
            await pending.promise;
        });
    });

    test("clears prior locale organizations and resets loading and error when swayLocaleId changes", async () => {
        const locale1Payload = makePayload(10, "Baltimore Org", 1);
        const locale2Deferred = deferred<OrganizationsPayload>();
        mockGet.mockResolvedValueOnce(locale1Payload).mockReturnValueOnce(locale2Deferred.promise);

        const { result, rerender } = renderHook((props: { swayLocaleId: number }) => useOrganizations(props), {
            initialProps: { swayLocaleId: 1 },
        });
        await waitFor(() => expect(result.current.loading).toBe(false));
        expect(result.current.data).toEqual(locale1Payload);

        rerender({ swayLocaleId: 2 });

        expect(result.current.data).toBeNull();
        expect(result.current.loading).toBe(true);
        expect(result.current.error).toBeNull();

        const locale2Payload = makePayload(20, "Maryland Org", 2);
        await act(async () => {
            locale2Deferred.resolve(locale2Payload);
            await locale2Deferred.promise;
        });

        expect(result.current.loading).toBe(false);
        expect(result.current.data).toEqual(locale2Payload);
    });

    test("does not fetch and stays loading when swayLocaleId is 0 until a positive locale id arrives", async () => {
        const locale2Payload = makePayload(20, "Maryland Org", 2);
        mockGet.mockResolvedValueOnce(locale2Payload);

        const { result, rerender } = renderHook((props: { swayLocaleId: number }) => useOrganizations(props), {
            initialProps: { swayLocaleId: 0 },
        });

        await act(async () => {
            await Promise.resolve();
        });
        expect(mockGet).not.toHaveBeenCalled();
        expect(result.current.loading).toBe(true);
        expect(result.current.data).toBeNull();

        await act(async () => {
            await result.current.refresh();
        });
        expect(mockGet).not.toHaveBeenCalled();
        expect(result.current.loading).toBe(true);
        expect(result.current.data).toBeNull();

        rerender({ swayLocaleId: 2 });
        await waitFor(() => expect(result.current.loading).toBe(false));

        expect(mockGet).toHaveBeenCalledTimes(1);
        expect(mockGet).toHaveBeenCalledWith("/public/organizations?sway_locale_id=2", {
            signal: expect.any(AbortSignal),
        });
        expect(result.current.data).toEqual(locale2Payload);
    });

    test("aborts an in-flight request and clears data when swayLocaleId changes to 0", async () => {
        const pending = deferred<OrganizationsPayload>();
        mockGet.mockReturnValueOnce(pending.promise);

        const { result, rerender } = renderHook((props: { swayLocaleId: number }) => useOrganizations(props), {
            initialProps: { swayLocaleId: 1 },
        });
        expect(mockGet).toHaveBeenCalledTimes(1);

        rerender({ swayLocaleId: 0 });
        expect(signalOf(0).aborted).toBe(true);
        expect(mockGet).toHaveBeenCalledTimes(1);
        expect(result.current.loading).toBe(true);
        expect(result.current.data).toBeNull();
    });
});
