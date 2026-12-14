import React, { useEffect, useRef, useState } from "react";
import { DarkTheme, DefaultTheme, NavigationContainer, NavigationContainerRef } from "@react-navigation/native";
import { useFonts } from "expo-font";
import * as SplashScreen from "expo-splash-screen";
import { GestureHandlerRootView } from "react-native-gesture-handler";
import { SafeAreaProvider } from "react-native-safe-area-context";
import Constants from "expo-constants";
import GooglePlacesSDK from "react-native-google-places-sdk";

import { useThemeStyles } from "./src/theme/useThemeStyles";
import { ThemeProvider, ThemeSurface } from "./src/theme/ThemeProvider";
import RootNavigator from "./src/navigation/RootNavigator";
import { linking } from "./src/navigation/linking";
import { BootstrapProvider } from "./src/state/BootstrapContext";
import { DeviceRegistrationProvider } from "./src/state/DeviceRegistrationContext";
import { usePushToken } from "./src/hooks/usePushToken";
import { useDeepLinkRouter } from "./src/hooks/useDeepLinkRouter";
import { UpdateBanner } from "./src/components/UpdateBanner";
import {
    applySyncUITestConfig,
    hasUITestLaunchConfig,
    prepareUITestLaunch,
    type SwayUITestLaunchProps,
} from "./src/utils/uiTestLaunch";
import "./global.css";
import { Platform } from "react-native";

SplashScreen.preventAutoHideAsync();

// @lat: [[mobile-expo-config#The Expo config file and the mobile type check#App root provider and font gating]]
function PushWiring({ navRef }: { navRef: React.RefObject<NavigationContainerRef<any> | null> }): null {
    usePushToken();
    useDeepLinkRouter(navRef);
    return null;
}

// @lat: [[mobile-expo-config#The Expo config file and the mobile type check#Why native handover happens in an effect, not at module scope]]
function useGooglePlacesInit(): void {
    useEffect(() => {
        const extra = Constants.expoConfig?.extra as
            | { googlePlacesApiKeyIOS?: string; googlePlacesApiKeyAndroid?: string }
            | undefined;
        const key = Platform.OS === "ios" ? extra?.googlePlacesApiKeyIOS : extra?.googlePlacesApiKeyAndroid;
        if (!key) return;
        try {
            GooglePlacesSDK.initialize(key);
        } catch {
            // @lat: [[mobile-expo-config#The Expo config file and the mobile type check#Why native handover happens in an effect, not at module scope]]
        }
    }, []);
}

function AppNavigation({ navRef }: { navRef: React.RefObject<NavigationContainerRef<any> | null> }) {
    const { colorScheme, colors, fonts } = useThemeStyles();
    const base = colorScheme === "dark" ? DarkTheme : DefaultTheme;
    const theme = React.useMemo(
        () => ({
            ...base,
            colors: {
                primary: colors.primary,
                background: colors.background,
                card: colors.card,
                text: colors.foreground,
                border: colors.border,
                notification: colors.destructive,
            },
            fonts: {
                regular: { ...base.fonts.regular, fontFamily: fonts.regular },
                medium: { ...base.fonts.medium, fontFamily: fonts.emphasis },
                bold: { ...base.fonts.bold, fontFamily: fonts.heading },
                heavy: { ...base.fonts.heavy, fontFamily: fonts.heading },
            },
        }),
        [base, colors, fonts],
    );
    return (
        <NavigationContainer ref={navRef} linking={linking} theme={theme}>
            <RootNavigator />
        </NavigationContainer>
    );
}

export default function App(props?: { swayUITest?: SwayUITestLaunchProps }) {
    const [initialUITestConfig] = useState<SwayUITestLaunchProps | undefined>(() => props?.swayUITest);
    const needsLaunchPrep = hasUITestLaunchConfig(initialUITestConfig);
    const [launchReady, setLaunchReady] = useState<boolean>(() => {
        if (!needsLaunchPrep) return true;
        applySyncUITestConfig(initialUITestConfig);
        return false;
    });
    const [fontsLoaded, fontsError] = useFonts({
        "MozillaHeadline-SemiBold": require("./assets/fonts/MozillaHeadline-SemiBold.ttf"),
        "MozillaText-Regular": require("./assets/fonts/MozillaText-Regular.ttf"),
        "MozillaText-SemiBold": require("./assets/fonts/MozillaText-SemiBold.ttf"),
        "OpenSans-Light": require("./assets/fonts/OpenSans-Light.ttf"),
        "OpenSans-Regular": require("./assets/fonts/OpenSans-Regular.ttf"),
        "OpenSans-SemiBold": require("./assets/fonts/OpenSans-SemiBold.ttf"),
    });
    const navRef = useRef<NavigationContainerRef<any> | null>(null);
    useGooglePlacesInit();
    const fontsSettled = fontsLoaded || fontsError != null;
    useEffect(() => {
        if (!needsLaunchPrep) return;
        let cancelled = false;
        prepareUITestLaunch(initialUITestConfig)
            .catch(() => undefined)
            .finally(() => {
                if (!cancelled) setLaunchReady(true);
            });
        return () => {
            cancelled = true;
        };
    }, [needsLaunchPrep, initialUITestConfig]);
    useEffect(() => {
        if (fontsSettled && launchReady) SplashScreen.hideAsync();
    }, [fontsSettled, launchReady]);
    if (!fontsSettled || !launchReady) return null;
    return (
        <GestureHandlerRootView style={{ flex: 1 }}>
            <SafeAreaProvider>
                <BootstrapProvider>
                    <ThemeProvider>
                        <ThemeSurface>
                            <DeviceRegistrationProvider>
                                <PushWiring navRef={navRef} />
                                <UpdateBanner />
                                <AppNavigation navRef={navRef} />
                            </DeviceRegistrationProvider>
                        </ThemeSurface>
                    </ThemeProvider>
                </BootstrapProvider>
            </SafeAreaProvider>
        </GestureHandlerRootView>
    );
}
