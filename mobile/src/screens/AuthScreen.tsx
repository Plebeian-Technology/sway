// @lat: [[identity-and-access#The sign-in challenge says which ceremony to run#Mobile authentication screen]]
import { useNavigation } from "@react-navigation/native";
import type { NativeStackNavigationProp } from "@react-navigation/native-stack";
import { KeyRound, Landmark, Megaphone, Vote } from "lucide-react-native";
import React, { useRef, useState } from "react";
import {
    ActivityIndicator,
    Image,
    KeyboardAvoidingView,
    Linking,
    Platform,
    ScrollView,
    Text,
    useWindowDimensions,
    View,
} from "react-native";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import { formatCountdown, RESEND_CODE_COOLDOWN_SECONDS } from "../../../app/frontend/sway_utils/resendCooldown";
import { ApiRequestError, NetworkError, RateLimitedError } from "../api/errors";
import { authEvents } from "../auth/authEvents";
import {
    NoPasskeyError,
    passkeyAuth,
    PasskeyCreateUnsupportedError,
    PasskeyProviderMissingError,
    PasskeyUnsupportedError,
    SessionSaveError,
} from "../auth/passkeyAuth";
import { smsAuth } from "../auth/smsAuth";
import PrivacyPolicyLink from "../components/PrivacyPolicyLink";
import { Card, CardContent, CardHeader, CardTitle } from "../components/ui/Card";
import { FormField } from "../components/ui/FormField";
import { Pressable } from "../components/ui/Pressable";
import { useSecondsUntil } from "../hooks/useSecondsUntil";
import type { AuthStackParamList } from "../navigation/types";
import { useThemeStyles } from "../theme/useThemeStyles";
import { PHONE_INPUT_TRANSFORMER, removeNonDigits } from "../utils/phone";

const CODE_STEP_MESSAGES = {
    invalidCode: "That code did not work. Check the code and try again.",
    rateLimited: "Too many attempts. Please try again later.",
    network: "Sway could not be reached. Check your connection and try again.",
    expiredToken: "Your code expired. Request a new code to continue.",
    alreadyRegistered: "This phone already has an account. Sign in with your passkey.",
    passkeyFailed: "Passkey setup failed. Please try again.",
    unavailable: "Something went wrong on our side. Please try again.",
};

const SHORT_AUTH_WINDOW_HEIGHT = 700;

const SIGN_IN_WITH_PASSKEY = "Sign in with a passkey";
const CONTINUE_WITH_PHONE = "Continue with phone number";

const SESSION_ENDED_NOTICE = "Your session ended. Sign in again with your passkey.";

const CODE_STEP_MESSAGE_BY_SERVER_CODE: Record<string, string> = {
    invalid_code: CODE_STEP_MESSAGES.invalidCode,
    invalid_sms_token: CODE_STEP_MESSAGES.expiredToken,
    phone_already_registered: CODE_STEP_MESSAGES.alreadyRegistered,
    invalid_passkey: CODE_STEP_MESSAGES.passkeyFailed,
    invalid_credentials: CODE_STEP_MESSAGES.passkeyFailed,
    onboarding_unavailable: CODE_STEP_MESSAGES.unavailable,
};

// @lat: [[mobile-auth-and-onboarding-flow#AuthScreen#Code step failure messages]]
const codeStepErrorMessage = (e: unknown, inPasskeyStep = false): string => {
    if (e instanceof NoPasskeyError) return PARITY_COPY.auth.passkeyPanel.passkeyDismissedMobile;
    if (e instanceof PasskeyProviderMissingError) return PARITY_COPY.auth.passkeyPanel.passkeyNoProviderAndroid;
    if (e instanceof PasskeyCreateUnsupportedError) {
        return Platform.OS === "ios"
            ? PARITY_COPY.auth.passkeyPanel.passkeyCreateUnsupportedIos
            : PARITY_COPY.auth.passkeyPanel.passkeyCreateUnsupportedAndroid;
    }
    if (e instanceof NetworkError) return CODE_STEP_MESSAGES.network;
    if (e instanceof RateLimitedError) {
        return e.retryAfterSeconds
            ? PARITY_COPY.auth.passkeyPanel.attemptsWait(e.retryAfterSeconds)
            : CODE_STEP_MESSAGES.rateLimited;
    }
    if (e instanceof ApiRequestError) {
        return CODE_STEP_MESSAGE_BY_SERVER_CODE[e.code] ?? PARITY_COPY.auth.passkeyPanel.verifyError;
    }
    return inPasskeyStep
        ? PARITY_COPY.auth.passkeyPanel.passkeyUnidentifiedMobile
        : PARITY_COPY.auth.passkeyPanel.verifyError;
};

const CODE_STEP_RESTART_CODES = ["invalid_sms_token", "phone_already_registered"];

interface ResendWait {
    untilMs: number;
    seconds: number;
}

const resendWaitFor = (seconds: number): ResendWait => ({ untilMs: Date.now() + seconds * 1000, seconds });

// @lat: [[mobile-auth-and-onboarding-flow#AuthStack#types.ts's AuthStackParamList]]
type Nav = NativeStackNavigationProp<AuthStackParamList, "Auth">;

export default function AuthScreen() {
    const nav = useNavigation<Nav>();
    const { height } = useWindowDimensions();
    const heroItems = height < SHORT_AUTH_WINDOW_HEIGHT ? HERO_ITEMS : [NOISE_HERO_ITEM, ...HERO_ITEMS];
    const { colors: t, shadow, protocol } = useThemeStyles();
    const { headline } = PARITY_COPY.auth.hero;
    const lastWord = headline.lastIndexOf(" ") + 1;

    // @lat: [[mobile-auth-and-onboarding-flow#AuthScreen]]
    const [showPhoneForm, setShowPhoneForm] = useState(false);
    const [phone, setPhone] = useState("");
    const [code, setCode] = useState("");
    const [isConfirmingPhone, setConfirmingPhone] = useState(false);
    const [isLoading, setLoading] = useState(false);
    const [error, setError] = useState<string | null>(null);
    const [notice, setNotice] = useState<string | null>(null);
    // @lat: [[mobile-bootstrap-lifecycle#Why a 401 wipes the cache instead of falling back to it]]
    const [sessionEnded] = useState(() => authEvents.unauthenticatedReason() === "session_expired");
    // @lat: [[mobile-auth-and-onboarding-flow#AuthScreen#Held SMS-verified token]]
    const heldSmsVerifiedToken = useRef<string | null>(null);
    // @lat: [[phone-verification-rate-limits#Why one phone gets one code a minute and ten a day#The cooldown clock on Send a new code]]
    const codeSentToPhone = useRef<string | null>(null);
    // @lat: [[phone-verification-rate-limits#Why one phone gets one code a minute and ten a day#The cooldown clock on Send a new code]]
    const [resendWait, setResendWait] = useState<ResendWait | null>(null);
    const resendSecondsLeft = useSecondsUntil(resendWait?.untilMs ?? null);
    const isResendCoolingDown = resendWait !== null && resendSecondsLeft > 0;

    const passkeyColor = showPhoneForm ? t.foreground : t.primaryForeground;
    const submitLabel = isConfirmingPhone
        ? PARITY_COPY.auth.passkeyPanel.confirmCode
        : PARITY_COPY.auth.passkeyPanel.continuePhone;

    const handleSubmit = async () => {
        if (removeNonDigits(phone).length !== 10) {
            setError(PARITY_COPY.auth.passkeyPanel.validationPhone);
            return;
        }
        setError(null);
        setNotice(null);

        if (isConfirmingPhone) {
            if (!code.trim()) return;
            setLoading(true);
            let inPasskeyStep = false;
            try {
                if (!heldSmsVerifiedToken.current) {
                    const { sms_verified_token } = await smsAuth.verifyCode(phone, code);
                    heldSmsVerifiedToken.current = sms_verified_token;
                }
                inPasskeyStep = true;
                await passkeyAuth.register(phone, heldSmsVerifiedToken.current);
                heldSmsVerifiedToken.current = null;
            } catch (e) {
                // @lat: [[identity-and-access#The sign-in challenge says which ceremony to run#Mobile passkey error translation#A session the device cannot save]]
                if (e instanceof SessionSaveError) {
                    handleCancel();
                    setError(e.message);
                    return;
                }
                const message = codeStepErrorMessage(e, inPasskeyStep);
                if (e instanceof ApiRequestError && CODE_STEP_RESTART_CODES.includes(e.code)) handleCancel();
                setError(message);
            } finally {
                setLoading(false);
            }
            return;
        }

        setLoading(true);
        try {
            await passkeyAuth.signIn(phone);
        } catch (e) {
            if (e instanceof PasskeyUnsupportedError) {
                nav.navigate("DeviceUnsupported");
                return;
            }
            if (e instanceof NoPasskeyError) {
                try {
                    await smsAuth.requestCode(phone);
                    codeSentToPhone.current = phone;
                    setResendWait(resendWaitFor(RESEND_CODE_COOLDOWN_SECONDS));
                    setConfirmingPhone(true);
                } catch (smsErr) {
                    if (
                        smsErr instanceof RateLimitedError &&
                        smsErr.retryAfterSeconds &&
                        codeSentToPhone.current === phone
                    ) {
                        setResendWait(resendWaitFor(smsErr.retryAfterSeconds));
                        setConfirmingPhone(true);
                    } else if (smsErr instanceof RateLimitedError && smsErr.retryAfterSeconds) {
                        setError(PARITY_COPY.auth.passkeyPanel.resendCodeWait(smsErr.retryAfterSeconds));
                    } else if (smsErr instanceof ApiRequestError && smsErr.code === "invalid_phone") {
                        setError(smsErr.message || PARITY_COPY.auth.passkeyPanel.validationPhone);
                    } else {
                        setError(PARITY_COPY.auth.passkeyPanel.requestCodeError);
                    }
                }
                return;
            }
            if (e instanceof RateLimitedError && e.retryAfterSeconds) {
                setError(PARITY_COPY.auth.passkeyPanel.signInWait(e.retryAfterSeconds));
                return;
            }
            setError(PARITY_COPY.auth.passkeyPanel.signInError);
        } finally {
            setLoading(false);
        }
    };

    const handleResendCode = async () => {
        setError(null);
        setNotice(null);
        setLoading(true);
        try {
            await smsAuth.requestCode(phone);
            codeSentToPhone.current = phone;
            heldSmsVerifiedToken.current = null;
            setCode("");
            setResendWait(resendWaitFor(RESEND_CODE_COOLDOWN_SECONDS));
            setNotice(PARITY_COPY.auth.passkeyPanel.codeResent);
        } catch (smsErr) {
            if (smsErr instanceof RateLimitedError && smsErr.retryAfterSeconds) {
                setResendWait(resendWaitFor(smsErr.retryAfterSeconds));
            } else {
                setError(PARITY_COPY.auth.passkeyPanel.requestCodeError);
            }
        } finally {
            setLoading(false);
        }
    };

    const handleDiscoverableSignIn = async () => {
        setLoading(true);
        setError(null);
        try {
            await passkeyAuth.signInDiscoverable();
        } catch (e) {
            if (e instanceof PasskeyUnsupportedError) {
                nav.navigate("DeviceUnsupported");
                return;
            }
            if (e instanceof NoPasskeyError) return;
            setError(PARITY_COPY.auth.passkeyPanel.signInError);
        } finally {
            setLoading(false);
        }
    };

    const handleCancel = () => {
        heldSmsVerifiedToken.current = null;
        setCode("");
        setConfirmingPhone(false);
        setError(null);
        setNotice(null);
    };

    // @lat: [[mobile-auth-and-onboarding-flow#AuthScreen#Why "Preview Sway" opens a browser instead of navigating]]
    const handlePreviewSway = () => void Linking.openURL(PARITY_COPY.auth.passkeyPanel.previewSwayUrl);

    return (
        <KeyboardAvoidingView
            behavior={Platform.OS === "ios" ? "padding" : undefined}
            className="flex-1 bg-dominant-light dark:bg-dominant-dark"
        >
            <ScrollView
                className="flex-1"
                contentContainerClassName="p-6"
                contentInsetAdjustmentBehavior="automatic"
                testID="auth-screen"
                keyboardShouldPersistTaps="handled"
            >
                <View className="flex-row items-center gap-3 mb-5" testID="auth-brand">
                    <Image
                        source={require("../../assets/sway-logo.png")}
                        accessibilityLabel="Sway"
                        className="w-11 h-11 rounded-xl"
                        resizeMode="cover"
                    />
                    <View className="flex-1">
                        <Text className="text-xl font-heading text-foreground-light dark:text-foreground-dark">
                            Sway
                        </Text>
                    </View>
                </View>

                <View className="gap-2.5 mb-5" testID="auth-hero">
                    <Text
                        accessibilityRole="header"
                        className="text-3xl font-heading leading-tight text-foreground-light dark:text-foreground-dark"
                    >
                        {protocol ? (
                            <>
                                {headline.slice(0, lastWord)}
                                <Text style={{ backgroundColor: t.primary, color: t.primaryForeground }}>
                                    {headline.slice(lastWord)}
                                </Text>
                            </>
                        ) : (
                            headline
                        )}
                    </Text>
                </View>

                <Card className="gap-5">
                    {showPhoneForm && (
                        <CardHeader className="gap-2 border-b border-border-soft-light dark:border-border-soft-dark pb-4">
                            <View className="flex-row items-start gap-3">
                                <View
                                    accessibilityElementsHidden={true}
                                    importantForAccessibility="no-hide-descendants"
                                    className="w-11 h-11 rounded-xl bg-accent-light dark:bg-accent-dark items-center justify-center"
                                    style={shadow}
                                >
                                    <KeyRound size={20} color={t.primaryForeground} />
                                </View>
                                <View className="flex-1 gap-1">
                                    <CardTitle className="text-xl leading-snug">
                                        {PARITY_COPY.auth.passkeyPanel.title}
                                    </CardTitle>
                                </View>
                            </View>
                        </CardHeader>
                    )}

                    <CardContent className="gap-2.5">
                        {sessionEnded && (
                            <Text
                                testID="auth-session-ended-notice"
                                accessibilityRole="alert"
                                className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark"
                            >
                                {SESSION_ENDED_NOTICE}
                            </Text>
                        )}
                        {!isConfirmingPhone && (
                            <>
                                <Pressable
                                    size="lg"
                                    testID="auth-passkey-cta"
                                    variant={showPhoneForm ? "outline" : "default"}
                                    onPress={handleDiscoverableSignIn}
                                    disabled={isLoading}
                                    accessibilityLabel={SIGN_IN_WITH_PASSKEY}
                                >
                                    <View className="flex-row items-center gap-2">
                                        <KeyRound size={16} color={passkeyColor} />
                                        <Text
                                            className="text-sm font-open-sans-semibold"
                                            style={{ color: passkeyColor }}
                                        >
                                            {SIGN_IN_WITH_PASSKEY}
                                        </Text>
                                    </View>
                                </Pressable>
                                {!showPhoneForm && (
                                    <>
                                        {error && (
                                            <Text
                                                accessibilityRole="alert"
                                                className="text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
                                            >
                                                {error}
                                            </Text>
                                        )}
                                        <Pressable
                                            size="lg"
                                            testID="auth-show-phone-cta"
                                            variant="outline"
                                            disabled={isLoading}
                                            onPress={() => {
                                                setError(null);
                                                setShowPhoneForm(true);
                                            }}
                                            accessibilityLabel={CONTINUE_WITH_PHONE}
                                        >
                                            <Text className="text-foreground-light dark:text-foreground-dark text-sm font-open-sans-semibold">
                                                {CONTINUE_WITH_PHONE}
                                            </Text>
                                        </Pressable>
                                    </>
                                )}
                            </>
                        )}

                        {showPhoneForm && (
                            <>
                                <FormField
                                    testID="auth-phone-field"
                                    label={PARITY_COPY.auth.passkeyPanel.phoneLabel}
                                    value={PHONE_INPUT_TRANSFORMER.input(phone)}
                                    onChangeText={(text) => {
                                        setPhone(PHONE_INPUT_TRANSFORMER.output(text));
                                        setError(null);
                                    }}
                                    placeholder={PARITY_COPY.auth.passkeyPanel.phonePlaceholder}
                                    keyboardType="phone-pad"
                                    autoComplete="tel"
                                    textContentType="telephoneNumber"
                                    maxLength={16}
                                    error={!isConfirmingPhone ? (error ?? undefined) : undefined}
                                    disabled={isConfirmingPhone || isLoading}
                                    accessibilityLabel={PARITY_COPY.auth.passkeyPanel.phoneLabel}
                                />

                                <Text className="text-xs font-open-sans-light leading-5 text-muted-foreground-light dark:text-muted-foreground-dark -mt-2 mb-1">
                                    {PARITY_COPY.auth.passkeyPanel.infoHint}
                                </Text>
                            </>
                        )}

                        {isConfirmingPhone && (
                            <FormField
                                testID="auth-code-field"
                                label={PARITY_COPY.auth.passkeyPanel.codeLabel}
                                value={code}
                                onChangeText={(text) => {
                                    setCode(text);
                                    setError(null);
                                }}
                                placeholder={PARITY_COPY.auth.passkeyPanel.codePlaceholder}
                                keyboardType="number-pad"
                                autoComplete="one-time-code"
                                textContentType="oneTimeCode"
                                maxLength={6}
                                error={isConfirmingPhone ? (error ?? undefined) : undefined}
                                disabled={isLoading}
                                accessibilityLabel={PARITY_COPY.auth.passkeyPanel.codeLabel}
                            />
                        )}

                        {showPhoneForm && (
                            <Pressable
                                size="lg"
                                testID="auth-submit-cta"
                                variant="default"
                                onPress={handleSubmit}
                                disabled={isLoading}
                                accessibilityLabel={submitLabel}
                            >
                                <Text className="text-primary-foreground-light dark:text-primary-foreground-dark text-sm font-open-sans-semibold">
                                    {submitLabel}
                                </Text>
                            </Pressable>
                        )}

                        {isConfirmingPhone && (
                            <>
                                {notice && (
                                    <Text
                                        testID="auth-code-notice"
                                        className="text-sm font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark"
                                    >
                                        {notice}
                                    </Text>
                                )}
                                <Pressable
                                    size="lg"
                                    testID="auth-resend-cta"
                                    variant="outline"
                                    onPress={handleResendCode}
                                    disabled={isLoading || isResendCoolingDown}
                                    accessibilityLabel={PARITY_COPY.auth.passkeyPanel.resendCode}
                                    accessibilityHint={
                                        isResendCoolingDown
                                            ? PARITY_COPY.auth.passkeyPanel.resendCodeWait(resendWait.seconds)
                                            : undefined
                                    }
                                    style={isResendCoolingDown ? { opacity: 0.75 } : undefined}
                                >
                                    <Text className="text-foreground-light dark:text-foreground-dark text-sm font-open-sans-semibold">
                                        {PARITY_COPY.auth.passkeyPanel.resendCode}
                                    </Text>
                                </Pressable>
                                <View
                                    testID="auth-resend-wait"
                                    accessible={isResendCoolingDown}
                                    accessibilityLiveRegion="polite"
                                    accessibilityLabel={
                                        isResendCoolingDown
                                            ? PARITY_COPY.auth.passkeyPanel.resendCodeWait(resendWait.seconds)
                                            : undefined
                                    }
                                >
                                    {isResendCoolingDown && (
                                        <Text
                                            testID="auth-resend-countdown"
                                            accessibilityElementsHidden={true}
                                            importantForAccessibility="no"
                                            className="text-center text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark"
                                            style={{ fontVariant: ["tabular-nums"] }}
                                        >
                                            {PARITY_COPY.auth.passkeyPanel.resendCodeIn(
                                                formatCountdown(resendSecondsLeft),
                                            )}
                                        </Text>
                                    )}
                                </View>
                            </>
                        )}

                        {isConfirmingPhone ? (
                            <Pressable
                                size="lg"
                                testID="auth-secondary-cta"
                                variant="outline"
                                onPress={handleCancel}
                                disabled={isLoading}
                                accessibilityLabel={PARITY_COPY.auth.passkeyPanel.cancelCta}
                            >
                                <Text className="text-foreground-light dark:text-foreground-dark text-sm font-open-sans-semibold">
                                    {PARITY_COPY.auth.passkeyPanel.cancelCta}
                                </Text>
                            </Pressable>
                        ) : (
                            <Pressable
                                size="lg"
                                testID="auth-secondary-cta"
                                variant="outline"
                                accessibilityRole="link"
                                onPress={handlePreviewSway}
                                accessibilityLabel={PARITY_COPY.auth.passkeyPanel.previewSway}
                            >
                                <Text className="text-foreground-light dark:text-foreground-dark text-sm font-open-sans-semibold">
                                    {PARITY_COPY.auth.passkeyPanel.previewSway}
                                </Text>
                            </Pressable>
                        )}

                        {isLoading && (
                            <View
                                testID="auth-loading-panel"
                                className="flex-row items-center gap-3 border border-border-light dark:border-border-dark rounded-xl px-4 py-3 bg-card-light dark:bg-card-dark"
                            >
                                <ActivityIndicator size="small" color={t.primary} />
                                <Text className="text-sm font-open-sans-semibold text-muted-foreground-light dark:text-muted-foreground-dark">
                                    {PARITY_COPY.auth.passkeyPanel.workingOn}
                                </Text>
                            </View>
                        )}
                    </CardContent>
                </Card>

                <PrivacyPolicyLink />

                <View className="gap-3 mt-5 mb-8" testID="auth-hero-features">
                    {heroItems.map(({ title, description, Icon, testID }) => (
                        <Card key={title} className="px-4 py-4 gap-3">
                            <View className="flex-row items-start gap-3.5">
                                <View className="w-10 h-10 rounded-xl bg-surface-3-light dark:bg-surface-3-dark border border-border-soft-light dark:border-border-soft-dark items-center justify-center">
                                    <Icon size={18} color={t.primary} testID={testID} />
                                </View>
                                <View className="flex-1 gap-1">
                                    <CardTitle className="text-base">{title}</CardTitle>
                                    <Text className="text-sm font-open-sans-light leading-5 text-muted-foreground-light dark:text-muted-foreground-dark">
                                        {description}
                                    </Text>
                                </View>
                            </View>
                        </Card>
                    ))}
                </View>
            </ScrollView>
        </KeyboardAvoidingView>
    );
}

const NOISE_HERO_ITEM = {
    title: "Cut through the noise",
    description: "Vote on the issues that matter, don't get bogged down by meaningless legislation.",
    Icon: Landmark,
    testID: "hero-icon-landmark",
};

const HERO_ITEMS = [
    {
        title: "Cast your vote",
        description: "Keep support and opposition obvious, fast, and readable on the first screen.",
        Icon: Vote,
        testID: "hero-icon-vote",
    },
    {
        title: "Reach the right people",
        description: "Use Sway to move from awareness to action without losing your place in the flow.",
        Icon: Megaphone,
        testID: "hero-icon-megaphone",
    },
] as const;
