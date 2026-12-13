// @lat: [[device-push-token-management#usePushToken, the mobile client hook]]
import { useEffect } from "react";
import { Platform } from "react-native";
import * as Notifications from "expo-notifications";
import Constants from "expo-constants";

import { apiClient } from "../api/client";
import { Routes } from "../api/routes";
import { useSession } from "./useSession";
import { useDeviceRegistrationWriter } from "../state/DeviceRegistrationContext";

export function usePushToken(): void {
    const { isAuthenticated } = useSession();
    // @lat: [[device-push-token-management#usePushToken, the mobile client hook]]
    const setRegistration = useDeviceRegistrationWriter();

    useEffect(() => {
        if (!isAuthenticated) {
            setRegistration({ registrationStatus: "idle", deviceToken: null, registerPushToken: undefined });
            return;
        }

        let cancelled = false;
        let registration: Promise<void> | undefined;
        let latestToken: string | undefined;
        let tokenVersion = 0;
        let tokenSave = Promise.resolve();

        const saveToken = (token: string) => {
            if (token === latestToken) return tokenSave;
            latestToken = token;
            const version = ++tokenVersion;
            const isCurrent = () => !cancelled && version === tokenVersion;
            setRegistration({ deviceToken: null, registrationStatus: "registering" });

            tokenSave = tokenSave.then(async () => {
                if (!isCurrent()) return;
                try {
                    await apiClient.patch(Routes.devicePushToken(), {
                        push_token: token,
                        platform: Platform.OS,
                        app_version: Constants.expoConfig?.version,
                    });
                    if (isCurrent()) setRegistration({ deviceToken: token, registrationStatus: "registered" });
                } catch {
                    if (isCurrent()) setRegistration({ registrationStatus: "failed" });
                }
            });
            return tokenSave;
        };

        const performRegistration = async (askPermission: boolean) => {
            const version = tokenVersion;
            const isCurrent = () => !cancelled && version === tokenVersion;
            try {
                // @lat: [[device-push-token-management#usePushToken, the mobile client hook]]
                const current = await Notifications.getPermissionsAsync();
                if (!isCurrent()) return;
                let status: string = current.status;
                if (askPermission && status !== "granted" && current.canAskAgain) {
                    status = (await Notifications.requestPermissionsAsync()).status;
                }
                if (!isCurrent()) return;
                if (status !== "granted") {
                    setRegistration({ deviceToken: null, registrationStatus: "idle" });
                    return;
                }

                latestToken = undefined;
                setRegistration({ deviceToken: null, registrationStatus: "registering" });
                const deviceToken = await Notifications.getDevicePushTokenAsync();
                if (isCurrent()) await saveToken(deviceToken.data);
                else await tokenSave;
            } catch {
                if (isCurrent()) setRegistration({ deviceToken: null, registrationStatus: "failed" });
            }
        };

        const register = (askPermission = false) => {
            if (cancelled) return Promise.resolve();
            registration ??= performRegistration(askPermission).finally(() => {
                registration = undefined;
            });
            return registration;
        };

        setRegistration({ registerPushToken: register });
        void register(true);
        const sub = Notifications.addPushTokenListener(async (token) => {
            if (!cancelled) await saveToken(token.data);
        });

        return () => {
            cancelled = true;
            sub.remove();
        };
    }, [isAuthenticated, setRegistration]);
}
