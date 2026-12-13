const mockPatch = jest.fn();
jest.mock("../../src/api/client", () => ({
    apiClient: {
        patch: (...args: unknown[]) => mockPatch(...(args as [string, unknown])),
    },
}));

const mockUseSession = jest.fn();
jest.mock("../../src/hooks/useSession", () => ({
    useSession: () => mockUseSession(),
}));

jest.mock("expo-constants", () => ({
    __esModule: true,
    default: { expoConfig: { version: "1.2.3" } },
}));

import React from "react";
import { renderHook, waitFor, act } from "@testing-library/react-native";
import * as Notifications from "expo-notifications";

import { usePushToken } from "../../src/hooks/usePushToken";
import { DeviceRegistrationProvider, useDeviceRegistration } from "../../src/state/DeviceRegistrationContext";

const wrapper = ({ children }: { children: React.ReactNode }) =>
    React.createElement(DeviceRegistrationProvider, null, children);

describe("usePushToken", () => {
    beforeEach(() => {
        mockPatch.mockReset().mockResolvedValue(undefined);
        (Notifications.getPermissionsAsync as jest.Mock)
            .mockReset()
            .mockResolvedValue({ status: "undetermined", canAskAgain: true });
        (Notifications.requestPermissionsAsync as jest.Mock).mockReset().mockResolvedValue({ status: "granted" });
        (Notifications.addPushTokenListener as jest.Mock).mockReset().mockReturnValue({ remove: jest.fn() });
        // The hook must call getDevicePushTokenAsync, never getExpoPushTokenAsync.
        // Give the device-token call a default fake answer so the checks below
        // can prove which one actually ran.
        (Notifications as unknown as { getDevicePushTokenAsync: jest.Mock }).getDevicePushTokenAsync = jest
            .fn()
            .mockResolvedValue({ data: "native-fcm-or-apns-token" });
    });

    test("does nothing when not authenticated", async () => {
        mockUseSession.mockReturnValue({ isAuthenticated: false });
        renderHook(() => usePushToken());
        await new Promise((r) => setTimeout(r, 0));
        expect(Notifications.requestPermissionsAsync).not.toHaveBeenCalled();
        expect(mockPatch).not.toHaveBeenCalled();
    });

    test("requests permission and PATCHes the native device token when authenticated", async () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true });
        renderHook(() => usePushToken());
        await waitFor(() => expect(mockPatch).toHaveBeenCalled());

        expect(Notifications.requestPermissionsAsync).toHaveBeenCalled();
        // The device's own token, not the Expo one.
        expect(
            (Notifications as unknown as { getDevicePushTokenAsync: jest.Mock }).getDevicePushTokenAsync,
        ).toHaveBeenCalled();
        expect(Notifications.getExpoPushTokenAsync).not.toHaveBeenCalled();

        const [path, body] = mockPatch.mock.calls[0];
        expect(path).toBe("/api/v1/devices/push_token");
        expect(body).toEqual(
            expect.objectContaining({
                push_token: "native-fcm-or-apns-token",
                platform: expect.stringMatching(/^(ios|android)$/),
            }),
        );
    });

    test("does NOT PATCH when permission is denied", async () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true });
        (Notifications.requestPermissionsAsync as jest.Mock).mockResolvedValueOnce({ status: "denied" });
        renderHook(() => usePushToken());
        await new Promise((r) => setTimeout(r, 50));
        expect(mockPatch).not.toHaveBeenCalled();
    });

    test("subscribes to addPushTokenListener for token rotation", async () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true });
        renderHook(() => usePushToken());
        await waitFor(() => expect(Notifications.addPushTokenListener).toHaveBeenCalled());
    });

    test("catches getPermissionsAsync rejection and marks registrationStatus failed", async () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true });
        (Notifications.getPermissionsAsync as jest.Mock).mockRejectedValueOnce(new Error("bridge error"));
        const { result } = renderHook(
            () => {
                usePushToken();
                return useDeviceRegistration();
            },
            { wrapper },
        );
        await waitFor(() => expect(result.current.registrationStatus).toBe("failed"));
    });

    test("clears stale confirmation if a registration attempt finds permission revoked", async () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true });
        const getPermissions = Notifications.getPermissionsAsync as jest.Mock;
        getPermissions.mockResolvedValue({ status: "granted" });
        const { result } = renderHook(
            () => {
                usePushToken();
                return useDeviceRegistration();
            },
            { wrapper },
        );
        await waitFor(() => expect(result.current.registrationStatus).toBe("registered"));

        getPermissions.mockResolvedValue({ status: "denied", canAskAgain: false });
        await act(async () => result.current.registerPushToken());
        expect(result.current.registrationStatus).toBe("idle");
        expect(result.current.deviceToken).toBeNull();
        expect(mockPatch).toHaveBeenCalledTimes(1);
    });

    test("retries a failed registration once for concurrent requests and clears the token on sign-out", async () => {
        let authed = true;
        mockUseSession.mockImplementation(() => ({ isAuthenticated: authed }));
        mockPatch.mockRejectedValueOnce(new Error("PATCH failed"));
        (Notifications.getPermissionsAsync as jest.Mock).mockResolvedValue({
            status: "granted",
            canAskAgain: true,
        });
        const { result, rerender } = renderHook(
            () => {
                usePushToken();
                return useDeviceRegistration();
            },
            { wrapper },
        );
        await waitFor(() => expect(result.current.registrationStatus).toBe("failed"));
        expect(result.current.deviceToken).toBeNull();

        const [onToken] = (Notifications.addPushTokenListener as jest.Mock).mock.calls[0];
        await act(async () => onToken({ data: "native-fcm-or-apns-token" }));
        expect(mockPatch).toHaveBeenCalledTimes(1);
        expect(result.current.registrationStatus).toBe("failed");

        mockPatch.mockClear();
        await act(async () => {
            await Promise.all([result.current.registerPushToken(), result.current.registerPushToken()]);
        });
        expect(mockPatch).toHaveBeenCalledTimes(1);
        expect(mockPatch).toHaveBeenCalledWith("/api/v1/devices/push_token", expect.any(Object));
        expect(result.current.registrationStatus).toBe("registered");
        expect(result.current.deviceToken).toBe("native-fcm-or-apns-token");

        authed = false;
        rerender({});
        await waitFor(() => expect(result.current.registrationStatus).toBe("idle"));
        expect(result.current.deviceToken).toBeNull();
    });

    test.each(["listener first", "request first"])("coalesces matching native token reports (%s)", async (order) => {
        mockUseSession.mockReturnValue({ isAuthenticated: true });
        (Notifications.getPermissionsAsync as jest.Mock).mockResolvedValue({ status: "granted" });
        mockPatch.mockResolvedValueOnce(undefined).mockRejectedValue(new Error("Redundant PATCH failed"));
        let finishLookup: (token: { data: string }) => void = () => {};
        (Notifications.getDevicePushTokenAsync as jest.Mock).mockImplementationOnce(
            () =>
                new Promise((resolve) => {
                    finishLookup = resolve;
                }),
        );
        const { result } = renderHook(
            () => {
                usePushToken();
                return useDeviceRegistration();
            },
            { wrapper },
        );
        await waitFor(() => expect(Notifications.getDevicePushTokenAsync).toHaveBeenCalled());
        const [onToken] = (Notifications.addPushTokenListener as jest.Mock).mock.calls[0];
        const nativeToken = { data: "apns-token" };
        if (order === "listener first") {
            await act(async () => onToken(nativeToken));
            await act(async () => finishLookup(nativeToken));
        } else {
            await act(async () => finishLookup(nativeToken));
            await act(async () => onToken(nativeToken));
        }

        expect(mockPatch).toHaveBeenCalledTimes(1);
        expect(mockPatch).toHaveBeenCalledWith("/api/v1/devices/push_token", {
            push_token: nativeToken.data,
            platform: expect.stringMatching(/^(ios|android)$/),
            app_version: "1.2.3",
        });
        expect(result.current.registrationStatus).toBe("registered");
        expect(result.current.deviceToken).toBe(nativeToken.data);
    });

    test("confirms the latest distinct token after serializing writes", async () => {
        mockUseSession.mockReturnValue({ isAuthenticated: true });
        (Notifications.getPermissionsAsync as jest.Mock).mockResolvedValue({ status: "granted" });
        let finishInitial: () => void = () => {};
        let finishRotation: () => void = () => {};
        mockPatch
            .mockImplementationOnce(
                () =>
                    new Promise<void>((resolve) => {
                        finishInitial = resolve;
                    }),
            )
            .mockImplementationOnce(
                () =>
                    new Promise<void>((resolve) => {
                        finishRotation = resolve;
                    }),
            );
        const { result } = renderHook(
            () => {
                usePushToken();
                return useDeviceRegistration();
            },
            { wrapper },
        );
        await waitFor(() => expect(mockPatch).toHaveBeenCalledTimes(1));
        const [onToken] = (Notifications.addPushTokenListener as jest.Mock).mock.calls[0];
        const rotatedToken = { data: "rotated-token" };
        act(() => {
            void onToken(rotatedToken);
        });
        expect(mockPatch).toHaveBeenCalledTimes(1);

        await act(async () => finishInitial());
        expect(mockPatch).toHaveBeenCalledTimes(2);
        expect(mockPatch).toHaveBeenLastCalledWith(
            "/api/v1/devices/push_token",
            expect.objectContaining({ push_token: rotatedToken.data, app_version: "1.2.3" }),
        );
        expect(result.current.registrationStatus).toBe("registering");
        expect(result.current.deviceToken).toBeNull();

        await act(async () => finishRotation());
        expect(result.current.registrationStatus).toBe("registered");
        expect(result.current.deviceToken).toBe(rotatedToken.data);
    });

    test("ignores in-flight addPushTokenListener completion after sign-out cleanup", async () => {
        let authed = true;
        mockUseSession.mockImplementation(() => ({ isAuthenticated: authed }));
        (Notifications.getPermissionsAsync as jest.Mock).mockResolvedValue({
            status: "granted",
            canAskAgain: true,
        });
        let capturedListener: ((token: { data: string }) => Promise<void>) | null = null;
        (Notifications.addPushTokenListener as jest.Mock).mockImplementation((cb) => {
            capturedListener = cb;
            return { remove: jest.fn() };
        });

        const { result, rerender } = renderHook(
            () => {
                usePushToken();
                return useDeviceRegistration();
            },
            { wrapper },
        );
        await waitFor(() => expect(result.current.registrationStatus).toBe("registered"));

        let resolveRotationPatch: (() => void) | null = null;
        mockPatch.mockImplementationOnce(
            () =>
                new Promise<void>((resolve) => {
                    resolveRotationPatch = resolve;
                }),
        );

        let rotationPromise: Promise<void> | undefined;
        act(() => {
            rotationPromise = capturedListener?.({ data: "rotated-token" });
        });
        expect(result.current.registrationStatus).toBe("registering");
        expect(result.current.deviceToken).toBeNull();
        await waitFor(() => expect(mockPatch).toHaveBeenCalledTimes(2));

        authed = false;
        rerender({});
        await waitFor(() => expect(result.current.registrationStatus).toBe("idle"));

        await act(async () => {
            resolveRotationPatch?.();
            await rotationPromise;
        });

        expect(result.current.registrationStatus).toBe("idle");
        expect(result.current.deviceToken).toBeNull();
    });
});
