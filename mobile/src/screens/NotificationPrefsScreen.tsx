// @lat: [[mobile-notification-prefs-screen#NotificationPrefsScreen]]
import React, { useCallback, useEffect, useEffectEvent, useRef, useState } from "react";
import { AccessibilityInfo, ActivityIndicator, AppState, Linking, ScrollView, View } from "react-native";
import { NativePressable as RNPressable } from "../components/ui/NativePressable";
import { Text } from "../components/ui/Text";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import * as Notifications from "expo-notifications";

import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import { PreferenceToggle } from "../components/PreferenceToggle";
import { Card } from "../components/ui/Card";
import { Pressable } from "../components/ui/Pressable";
import { useNotificationPrefs, type NotificationPrefKey } from "../hooks/useNotificationPrefs";
import { apiClient } from "../api/client";
import {
    ApiRequestError,
    GENERIC_ERROR_MESSAGE,
    NetworkError,
    RateLimitedError,
    UnauthorizedError,
} from "../api/errors";
import { Routes } from "../api/routes";
import { useDeviceRegistration } from "../state/DeviceRegistrationContext";
import { useThemeStyles } from "../theme/useThemeStyles";

interface ToggleRowSpec {
    key: NotificationPrefKey;
    label: string;
    description: string;
    defaultEnabled: boolean;
}

const TOGGLE_ROWS: ToggleRowSpec[] = [
    {
        key: "botm_announcement",
        label: PARITY_COPY.notifications.botmAnnouncement.label,
        description: PARITY_COPY.notifications.botmAnnouncement.description,
        defaultEnabled: true,
    },
    {
        key: "org_position_taken",
        label: PARITY_COPY.notifications.orgPositionTaken.label,
        description: PARITY_COPY.notifications.orgPositionTaken.description,
        defaultEnabled: false,
    },
];

type PushPermission = "loading" | "granted" | "denied" | "undetermined";

type CadenceValue = "every_change" | "daily" | "weekly";

const CADENCE_OPTIONS: { value: CadenceValue; label: string }[] = [
    { value: "every_change", label: PARITY_COPY.orgNotifications.cadenceEveryChange },
    { value: "daily", label: PARITY_COPY.orgNotifications.cadenceDaily },
    { value: "weekly", label: PARITY_COPY.orgNotifications.cadenceWeekly },
];

interface OrgDefaultsPayload {
    org_position_taken?: boolean | null;
    org_position_cadence_default?: CadenceValue;
    notify_on_new_position_default?: boolean;
    notify_on_support_change_default?: boolean;
    notify_on_summary_change_default?: boolean;
}

type SaveState = { kind: "idle" } | { kind: "saving" } | { kind: "saved" } | { kind: "error"; message: string };

const SAVED_VISIBLE_MS = 4000;

function saveErrorMessage(e: unknown): string {
    if (
        e instanceof ApiRequestError &&
        !(e instanceof NetworkError) &&
        !(e instanceof UnauthorizedError) &&
        !(e instanceof RateLimitedError) &&
        e.status !== undefined &&
        e.status >= 400 &&
        e.status < 500 &&
        e.message &&
        e.message !== GENERIC_ERROR_MESSAGE
    ) {
        return e.message;
    }
    return PARITY_COPY.notifications.saveError;
}

// @lat: [[mobile-notification-prefs-screen#Save feedback and pinned footer]]
function useOrgDefaultsForm() {
    const [loading, setLoading] = useState<boolean>(true);
    const [loadError, setLoadError] = useState<string | null>(null);
    const [saveState, setSaveState] = useState<SaveState>({ kind: "idle" });
    const inFlight = useRef<boolean>(false);

    const [notifyNewPos, setNotifyNewPosRaw] = useState<boolean>(true);
    const [notifySupportChange, setNotifySupportChangeRaw] = useState<boolean>(true);
    const [notifySummaryChange, setNotifySummaryChangeRaw] = useState<boolean>(true);
    const [cadence, setCadenceRaw] = useState<CadenceValue>("every_change");

    const dismissStatus = useCallback(() => {
        setSaveState((prev) => (prev.kind === "saved" || prev.kind === "error" ? { kind: "idle" } : prev));
    }, []);

    const setNotifyNewPos = useCallback(
        (v: boolean) => {
            if (inFlight.current) return;
            dismissStatus();
            setNotifyNewPosRaw(v);
        },
        [dismissStatus],
    );
    const setNotifySupportChange = useCallback(
        (v: boolean) => {
            if (inFlight.current) return;
            dismissStatus();
            setNotifySupportChangeRaw(v);
        },
        [dismissStatus],
    );
    const setNotifySummaryChange = useCallback(
        (v: boolean) => {
            if (inFlight.current) return;
            dismissStatus();
            setNotifySummaryChangeRaw(v);
        },
        [dismissStatus],
    );
    const setCadence = useCallback(
        (v: CadenceValue) => {
            if (inFlight.current) return;
            dismissStatus();
            setCadenceRaw(v);
        },
        [dismissStatus],
    );

    const loadDefaults = useCallback(async () => {
        setLoading(true);
        setLoadError(null);
        try {
            const data = await apiClient.get<OrgDefaultsPayload>(Routes.orgNotificationDefaults());
            if (data.notify_on_new_position_default !== undefined)
                setNotifyNewPosRaw(data.notify_on_new_position_default);
            if (data.notify_on_support_change_default !== undefined)
                setNotifySupportChangeRaw(data.notify_on_support_change_default);
            if (data.notify_on_summary_change_default !== undefined)
                setNotifySummaryChangeRaw(data.notify_on_summary_change_default);
            if (data.org_position_cadence_default !== undefined) setCadenceRaw(data.org_position_cadence_default);
        } catch {
            setLoadError("Couldn't load organization defaults.");
        } finally {
            setLoading(false);
        }
    }, []);

    useEffect(() => {
        void loadDefaults();
    }, [loadDefaults]);

    useEffect(() => {
        if (saveState.kind === "saved") {
            AccessibilityInfo.announceForAccessibility(PARITY_COPY.notifications.saved);
            const timer = setTimeout(() => setSaveState({ kind: "idle" }), SAVED_VISIBLE_MS);
            return () => clearTimeout(timer);
        }
        if (saveState.kind === "error") {
            AccessibilityInfo.announceForAccessibility(saveState.message);
        }
        return undefined;
    }, [saveState]);

    const save = useCallback(async () => {
        if (inFlight.current) return;
        inFlight.current = true;
        setSaveState({ kind: "saving" });
        try {
            await apiClient.patch(Routes.orgNotificationDefaults(), {
                notify_on_new_position_default: notifyNewPos,
                notify_on_support_change_default: notifySupportChange,
                notify_on_summary_change_default: notifySummaryChange,
                org_position_cadence_default: cadence,
            });
            setSaveState({ kind: "saved" });
        } catch (e) {
            setSaveState({ kind: "error", message: saveErrorMessage(e) });
        } finally {
            inFlight.current = false;
        }
    }, [notifyNewPos, notifySupportChange, notifySummaryChange, cadence]);

    return {
        loading,
        loadError,
        saveState,
        save,
        notifyNewPos,
        setNotifyNewPos,
        notifySupportChange,
        setNotifySupportChange,
        notifySummaryChange,
        setNotifySummaryChange,
        cadence,
        setCadence,
    };
}

type OrgDefaultsForm = ReturnType<typeof useOrgDefaultsForm>;

// @lat: [[org-notification-cascade-and-defaults#Mobile: NotificationPrefsScreen organization position updates card]]
function OrgDefaultsCard({ form }: { form: OrgDefaultsForm }) {
    const { shadow } = useThemeStyles();
    const {
        loading,
        loadError,
        saveState,
        notifyNewPos,
        setNotifyNewPos,
        notifySupportChange,
        setNotifySupportChange,
        notifySummaryChange,
        setNotifySummaryChange,
        cadence,
        setCadence,
    } = form;
    const saving = saveState.kind === "saving";

    return (
        <View className="px-4 pt-4">
            <Card testID="org-defaults-card">
                <Text
                    testID="org-defaults-card-title"
                    className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark"
                >
                    {PARITY_COPY.orgNotifications.panelTitle}
                </Text>
                <Text className="text-sm font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                    {PARITY_COPY.orgNotifications.panelDescription}
                </Text>

                {loading ? (
                    <ActivityIndicator
                        testID="org-defaults-loading"
                        accessibilityLabel="Loading organization defaults"
                    />
                ) : null}

                {loadError ? (
                    <Text
                        testID="org-defaults-error"
                        accessibilityRole="alert"
                        className="text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
                    >
                        {loadError}
                    </Text>
                ) : null}

                {!loading ? (
                    <>
                        {/* @lat: [[org-notification-cascade-and-defaults#Mobile: NotificationPrefsScreen organization position updates card]] */}
                        <Text className="text-xs font-open-sans-semibold tracking-widest uppercase text-muted-foreground-light dark:text-muted-foreground-dark">
                            {PARITY_COPY.orgNotifications.defaultsEventsLabel}
                        </Text>

                        <PreferenceToggle
                            name="notify_on_new_position_default"
                            label={PARITY_COPY.orgNotifications.eventNewPosition}
                            description="Notify by default when Sway records a new position from this organization."
                            value={notifyNewPos}
                            disabled={saving}
                            onValueChange={setNotifyNewPos}
                            testID="org-default-toggle-new-position"
                        />
                        <PreferenceToggle
                            name="notify_on_support_change_default"
                            label={PARITY_COPY.orgNotifications.eventSupportChange}
                            description="Notify by default when Sway records a change in this organization's for/against position."
                            value={notifySupportChange}
                            disabled={saving}
                            onValueChange={setNotifySupportChange}
                            testID="org-default-toggle-support-change"
                        />
                        <PreferenceToggle
                            name="notify_on_summary_change_default"
                            label={PARITY_COPY.orgNotifications.eventSummaryChange}
                            description="Notify by default when Sway records a change to this organization's position summary."
                            value={notifySummaryChange}
                            disabled={saving}
                            onValueChange={setNotifySummaryChange}
                            testID="org-default-toggle-summary-change"
                        />

                        <Text className="text-xs font-open-sans-semibold tracking-widest uppercase text-muted-foreground-light dark:text-muted-foreground-dark">
                            {PARITY_COPY.orgNotifications.defaultsCadenceLabel}
                        </Text>
                        <View
                            className="flex-row gap-2 flex-wrap"
                            testID="org-defaults-cadence-picker"
                            accessibilityLabel="Default delivery cadence"
                        >
                            {CADENCE_OPTIONS.map((opt) => {
                                const isSelected = cadence === opt.value;
                                return (
                                    <RNPressable
                                        key={opt.value}
                                        testID={`org-defaults-cadence-${opt.value}`}
                                        accessibilityRole="button"
                                        accessibilityLabel={opt.label}
                                        accessibilityState={{ selected: isSelected, disabled: saving }}
                                        disabled={saving}
                                        onPress={() => setCadence(opt.value)}
                                        className={`min-h-[44px] px-4 py-2 rounded-lg border items-center justify-center ${
                                            isSelected
                                                ? "bg-accent-light dark:bg-accent-dark border-accent-light dark:border-accent-dark"
                                                : "bg-surface-3-light dark:bg-surface-3-dark border-border-strong-light dark:border-border-strong-dark"
                                        }`}
                                        style={isSelected ? shadow : undefined}
                                    >
                                        <Text
                                            className={`text-sm font-open-sans-semibold ${
                                                isSelected
                                                    ? "text-primary-foreground-light dark:text-primary-foreground-dark"
                                                    : "text-foreground-light dark:text-foreground-dark"
                                            }`}
                                        >
                                            {opt.label}
                                        </Text>
                                    </RNPressable>
                                );
                            })}
                        </View>
                    </>
                ) : null}
            </Card>
        </View>
    );
}

// @lat: [[test-push-device-targeting#Why NotificationPrefsScreen test mocks DeviceRegistrationContext]]
function PushTab() {
    const [permStatus, setPermStatus] = useState<PushPermission>("loading");
    const [registeringAfterGrant, setRegisteringAfterGrant] = useState(false);
    const [postResult, setPostResult] = useState<{ token: string; status: "queued" | "error" } | null>(null);
    const [sendingTest, setSendingTest] = useState(false);
    const testInFlight = useRef(false);
    const permissionCheck = useRef(0);
    const lastPermission = useRef<{ status: PushPermission; revision: number }>({ status: "loading", revision: 0 });
    const { registrationStatus, deviceToken, registerPushToken } = useDeviceRegistration();

    const refreshPerm = useCallback(async () => {
        const check = ++permissionCheck.current;
        let status: PushPermission = "undetermined";
        try {
            const permission = await Notifications.getPermissionsAsync();
            if (permission.status === "granted") status = "granted";
            if (permission.status === "denied" && !permission.canAskAgain) status = "denied";
        } catch {}
        const previous = lastPermission.current;
        if (check !== permissionCheck.current || status === previous.status) return;
        const revision = previous.revision + 1;
        lastPermission.current = { status, revision };
        const registerAfterGrant =
            status === "granted" && (previous.status !== "loading" || registrationStatus === "idle");
        setRegisteringAfterGrant(registerAfterGrant);
        setPermStatus(status);
        if (status !== "granted") setPostResult(null);
        if (!registerAfterGrant) return;
        try {
            await registerPushToken();
        } finally {
            if (lastPermission.current.revision === revision) setRegisteringAfterGrant(false);
        }
    }, [registrationStatus, registerPushToken]);

    const refreshCurrentPermission = useEffectEvent(refreshPerm);

    useEffect(() => {
        void refreshCurrentPermission();
        const subscription = AppState.addEventListener("change", (state) => {
            if (state === "active") void refreshCurrentPermission();
        });
        return () => {
            permissionCheck.current += 1;
            lastPermission.current = { status: "loading", revision: lastPermission.current.revision + 1 };
            subscription.remove();
        };
    }, []);

    const onEnable = useCallback(async () => {
        try {
            await Notifications.requestPermissionsAsync();
        } catch {}
        await refreshPerm();
    }, [refreshPerm]);

    const onOpenSettings = useCallback(() => {
        Linking.openSettings();
    }, []);

    // @lat: [[test-push-device-targeting#Mobile: only usePushToken sends the token to the server]]
    const testToken =
        permStatus === "granted" && !registeringAfterGrant && registrationStatus === "registered" ? deviceToken : null;
    const testStatus = testToken && postResult?.token === testToken ? postResult.status : null;

    const onTest = useCallback(async () => {
        if (!testToken || testInFlight.current) return;
        testInFlight.current = true;
        setSendingTest(true);
        setPostResult(null);
        try {
            await apiClient.post(Routes.testPush(), { push_token: testToken });
            setPostResult({ token: testToken, status: "queued" });
        } catch {
            setPostResult({ token: testToken, status: "error" });
        } finally {
            testInFlight.current = false;
            setSendingTest(false);
        }
    }, [testToken]);

    return (
        <View className="px-4 pt-4">
            <Card testID="push-tab-section">
                <Text className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                    {PARITY_COPY.notifications.push.title}
                </Text>

                {permStatus === "loading" ? (
                    <ActivityIndicator accessibilityLabel="Loading push permission status" />
                ) : null}

                {permStatus === "undetermined" ? (
                    <Pressable
                        testID="push-enable-cta"
                        onPress={onEnable}
                        accessibilityLabel={PARITY_COPY.notifications.push.enableCta}
                    >
                        <Text className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                            {PARITY_COPY.notifications.push.enableCta}
                        </Text>
                    </Pressable>
                ) : null}

                {permStatus === "denied" ? (
                    <>
                        <Text className="text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark">
                            {PARITY_COPY.notifications.push.deniedCopy}
                        </Text>
                        <Pressable
                            testID="push-settings-cta"
                            variant="outline"
                            onPress={onOpenSettings}
                            accessibilityLabel="Open device Settings to enable push notifications"
                        >
                            <Text className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                                {PARITY_COPY.notifications.push.settingsCta}
                            </Text>
                        </Pressable>
                    </>
                ) : null}

                {permStatus === "granted" &&
                (registeringAfterGrant || registrationStatus === "idle" || registrationStatus === "registering") ? (
                    <Text
                        testID="push-registering-status"
                        className="text-sm font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark"
                    >
                        {PARITY_COPY.notifications.push.registeringCopy}
                    </Text>
                ) : null}

                {permStatus === "granted" && !registeringAfterGrant && registrationStatus === "failed" ? (
                    <>
                        <Text className="text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark">
                            {PARITY_COPY.notifications.push.registrationErrorCopy}
                        </Text>
                        <Pressable testID="push-retry-cta" variant="outline" onPress={registerPushToken}>
                            <Text className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                                {PARITY_COPY.notifications.push.retryRegistrationCta}
                            </Text>
                        </Pressable>
                    </>
                ) : null}

                {testToken ? (
                    <>
                        {testStatus === "queued" ? (
                            <Text className="text-sm font-open-sans-light text-foreground-light dark:text-foreground-dark">
                                {PARITY_COPY.notifications.push.testQueuedCopy}
                            </Text>
                        ) : (
                            <Text className="text-sm font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                                {PARITY_COPY.notifications.push.subscribedCopy}
                            </Text>
                        )}
                        {testStatus === "error" ? (
                            <Text className="text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark">
                                {PARITY_COPY.notifications.push.testSendErrorCopy}
                            </Text>
                        ) : null}
                        <Pressable
                            testID="push-test-cta"
                            variant="outline"
                            onPress={onTest}
                            disabled={sendingTest}
                            accessibilityLabel="Send a test push notification to this device"
                            accessibilityState={sendingTest ? { busy: true } : undefined}
                        >
                            <Text className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                                {PARITY_COPY.notifications.push.testCta}
                            </Text>
                        </Pressable>
                    </>
                ) : null}
            </Card>
        </View>
    );
}

export default function NotificationPrefsScreen() {
    const { prefs, loading, error: loadError, toggle, refresh } = useNotificationPrefs();
    const orgForm = useOrgDefaultsForm();
    const insets = useSafeAreaInsets();
    const { saveState } = orgForm;
    const saving = saveState.kind === "saving";
    const [error, setError] = useState<string | null>(null);
    const [pending, setPending] = useState<ReadonlySet<NotificationPrefKey>>(() => new Set());
    const pendingKeys = useRef(new Set<NotificationPrefKey>());

    const onToggle = async (key: NotificationPrefKey, next: boolean) => {
        if (loading || loadError || pendingKeys.current.has(key)) return;
        setError(null);
        pendingKeys.current.add(key);
        setPending(new Set(pendingKeys.current));
        try {
            await toggle(key, next);
        } catch (e) {
            setError(e instanceof Error ? e.message : PARITY_COPY.notifications.errorSave);
        } finally {
            pendingKeys.current.delete(key);
            setPending(new Set(pendingKeys.current));
        }
    };

    const displayedError = loadError ? PARITY_COPY.notifications.errorLoad : error;

    return (
        <View className="flex-1 bg-dominant-light dark:bg-dominant-dark">
            <ScrollView
                className="flex-1"
                contentInsetAdjustmentBehavior="automatic"
                testID="notification-prefs-screen"
            >
                <View className="p-6">
                    <Text className="text-2xl font-heading text-foreground-light dark:text-foreground-dark">
                        {PARITY_COPY.notifications.title}
                    </Text>
                    <Text className="text-base font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark mt-2">
                        {PARITY_COPY.notifications.lead}
                    </Text>
                </View>

                {loading ? (
                    <View className="p-6">
                        <ActivityIndicator accessibilityLabel="Loading preferences" />
                    </View>
                ) : null}

                <View className="px-4">
                    <Card testID="notification-prefs-card">
                        {TOGGLE_ROWS.map((row) => {
                            const pref = prefs.find((p) => p.key === row.key);
                            return (
                                <PreferenceToggle
                                    key={row.key}
                                    name={row.key}
                                    label={row.label}
                                    description={row.description}
                                    value={pref?.enabled ?? row.defaultEnabled}
                                    disabled={loading || loadError !== null || pending.has(row.key)}
                                    onValueChange={(next) => onToggle(row.key, next)}
                                />
                            );
                        })}
                        {displayedError ? (
                            <Text
                                testID="notification-prefs-error"
                                accessibilityRole="alert"
                                className="text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
                            >
                                {displayedError}
                            </Text>
                        ) : null}
                        {loadError ? (
                            <Pressable testID="notification-prefs-retry" variant="outline" onPress={refresh}>
                                <Text className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                                    Try again
                                </Text>
                            </Pressable>
                        ) : null}
                    </Card>
                </View>

                <PushTab />

                <OrgDefaultsCard form={orgForm} />
            </ScrollView>

            <View
                testID="notification-prefs-footer"
                className="px-4 pt-3 gap-2 border-t border-border-strong-light dark:border-border-strong-dark bg-dominant-light dark:bg-dominant-dark"
                style={{ paddingBottom: Math.max(insets.bottom, 12) }}
            >
                {saveState.kind === "saved" ? (
                    <View testID="notification-prefs-save-status" accessibilityLiveRegion="polite">
                        <Text className="text-sm font-open-sans-semibold text-success-light dark:text-success-dark">
                            {PARITY_COPY.notifications.saved}
                        </Text>
                    </View>
                ) : null}
                {saveState.kind === "error" ? (
                    <View
                        testID="notification-prefs-save-error"
                        accessibilityRole="alert"
                        accessibilityLiveRegion="assertive"
                    >
                        <Text className="text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark">
                            {saveState.message}
                        </Text>
                    </View>
                ) : null}
                <Pressable
                    testID="org-defaults-save"
                    accessibilityLabel={PARITY_COPY.orgNotifications.savePreferences}
                    accessibilityState={{ busy: saving }}
                    onPress={orgForm.save}
                    disabled={saving || orgForm.loading || orgForm.loadError !== null}
                    className="min-h-[44px]"
                >
                    <Text className="text-sm font-open-sans-semibold text-primary-foreground-light dark:text-primary-foreground-dark">
                        {saving ? PARITY_COPY.notifications.saving : PARITY_COPY.orgNotifications.savePreferences}
                    </Text>
                </Pressable>
            </View>
        </View>
    );
}
