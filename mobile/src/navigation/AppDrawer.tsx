import React, { useState } from "react";
import { Alert, View } from "react-native";
import { Text } from "../components/ui/Text";
import {
    createDrawerNavigator,
    DrawerContentScrollView,
    DrawerItemList,
    type DrawerContentComponentProps,
} from "@react-navigation/drawer";
import { getFocusedRouteNameFromRoute, type RouteProp } from "@react-navigation/native";
import { Bookmark, FileText, Newspaper, Users, Building2, ShieldCheck, User, LogOut } from "lucide-react-native";
import { StatusBar } from "expo-status-bar";
import { SafeAreaView, useSafeAreaInsets } from "react-native-safe-area-context";

import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import { useOptionalBootstrap } from "../hooks/useBootstrap";
import { useSession } from "../hooks/useSession";
import { useUserProfile } from "../hooks/useUserProfile";
import { useThemeStyles } from "../theme/useThemeStyles";
import { chromeColors } from "../theme/chrome";
import DrawerBrandBlock from "../components/DrawerBrandBlock";
import { SwayLocalePickerSheet } from "../components/SwayLocalePickerSheet";
import { Pressable } from "../components/ui/Pressable";
import type { AppDrawerParamList } from "./types";
import FeedStack from "./FeedStack";
import HomeStack from "./HomeStack";
import BillsStack from "./BillsStack";
import LegislatorsStack from "./LegislatorsStack";
import OrgsStack from "./OrgsStack";
import ProfileStack from "./ProfileStack";
import AdminStack from "./AdminStack";

// @lat: [[mobile-tab-navigation-architecture#AppDrawer]]
const Drawer = createDrawerNavigator<AppDrawerParamList>();

const TOP_LEVEL_ROUTE_NAMES = [
    "FeedList",
    "BillOfTheMonth",
    "BillsList",
    "PastBillsOfTheMonth",
    "LegislatorsList",
    "OrgsList",
    "ProfileHub",
    "AdminHub",
];

// @lat: [[mobile-tab-navigation-architecture#AppDrawer#Drawer panel padding comes from the root SafeAreaView]]
const DRAWER_CONTENT_SPACING = 12;

// @lat: [[mobile-tab-navigation-architecture#AppDrawer#Edge swipe opens the drawer only on top level screens]]
export const isTopLevelRouteFocused = (route: RouteProp<AppDrawerParamList>): boolean => {
    const focusedRouteName = getFocusedRouteNameFromRoute(route);
    return focusedRouteName === undefined || TOP_LEVEL_ROUTE_NAMES.includes(focusedRouteName);
};

// @lat: [[mobile-chrome-and-scroll-layout#The drawer panel opens with a brand block]]
// @lat: [[mobile-admin-area#The drawer locale switcher]]
const DrawerContent: React.FC<DrawerContentComponentProps> = (props) => {
    const focusedRoute = props.state.routes[props.state.index];
    const focusedOptions = props.descriptors[focusedRoute.key]?.options;
    const { user } = useUserProfile();
    const { signOut } = useSession();
    const { colors, fonts, radii } = useThemeStyles();
    const [signingOut, setSigningOut] = useState(false);
    const bootstrapCtx = useOptionalBootstrap();
    const locales = bootstrapCtx?.bootstrap?.sway_locales ?? [];
    const currentLocale =
        (bootstrapCtx?.selectedSwayLocaleId != null
            ? locales.find((locale) => locale.id === bootstrapCtx.selectedSwayLocaleId)
            : undefined) ??
        bootstrapCtx?.bootstrap?.locale ??
        null;

    const onSignOut = async () => {
        if (signingOut) return;
        setSigningOut(true);
        try {
            await signOut();
        } catch {
            Alert.alert("Sign out incomplete", "Please try again.");
        } finally {
            setSigningOut(false);
        }
    };

    return (
        <View style={{ flex: 1 }}>
            <DrawerContentScrollView {...props} contentContainerStyle={focusedOptions?.drawerContentContainerStyle}>
                <DrawerBrandBlock />
                {user?.is_sway_admin === true && locales.length > 0 ? (
                    <View className="mb-3" testID="drawer-admin-locale-picker">
                        <Text className="mb-1 px-1 text-xs font-open-sans-semibold uppercase text-muted-foreground-light dark:text-muted-foreground-dark">
                            Sway Locale
                        </Text>
                        <SwayLocalePickerSheet
                            locales={locales}
                            currentLocale={currentLocale}
                            onSelect={(id) => {
                                void bootstrapCtx?.refetch(id);
                                props.navigation.closeDrawer();
                            }}
                            testID="drawer-locale-picker-trigger"
                            withHoriztonalMargin={false}
                        />
                    </View>
                ) : null}
                <DrawerItemList {...props} />
            </DrawerContentScrollView>
            {/* @lat: [[mobile-tab-navigation-architecture#AppDrawer#Sign Out stays below the drawer links]] */}
            <View
                style={{
                    borderTopWidth: 1,
                    borderTopColor: colors.border,
                    padding: DRAWER_CONTENT_SPACING,
                }}
            >
                <Pressable
                    variant="ghost"
                    size="lg"
                    className="flex-row gap-3"
                    style={{ borderRadius: radii.drawer, justifyContent: "flex-start" }}
                    testID="drawer-sign-out"
                    accessibilityLabel={PARITY_COPY.profile.rows.signOut}
                    accessibilityHint="Signs out of this device"
                    accessibilityState={{ busy: signingOut }}
                    disabled={signingOut}
                    onPress={onSignOut}
                >
                    <LogOut size={24} color={colors.foreground} />
                    <Text style={{ color: colors.foreground, fontFamily: fonts.emphasis, fontSize: 16, flexShrink: 1 }}>
                        {signingOut ? "Signing out…" : PARITY_COPY.profile.rows.signOut}
                    </Text>
                </Pressable>
            </View>
        </View>
    );
};

const renderDrawerContent = (props: DrawerContentComponentProps): React.ReactElement => <DrawerContent {...props} />;

const AppDrawer: React.FC = () => {
    const { radii, colors: t, fonts, colorScheme } = useThemeStyles();
    const chrome = chromeColors(colorScheme, t);
    const insets = useSafeAreaInsets();
    const { user } = useUserProfile();

    return (
        <View className="flex-1 bg-dominant-light dark:bg-dominant-dark" testID="app-shell">
            {/* @lat: [[mobile-chrome-and-scroll-layout#The brand band runs up under the status bar]] */}
            <StatusBar style="light" />
            <View testID="app-shell-top-inset" style={{ height: insets.top, backgroundColor: chrome.band }} />
            <SafeAreaView
                className="flex-1 bg-dominant-light dark:bg-dominant-dark"
                edges={["left", "right", "bottom"]}
            >
                <Drawer.Navigator
                    initialRouteName="Feed"
                    drawerContent={renderDrawerContent}
                    screenOptions={({ route }) => ({
                        headerShown: false,
                        swipeEnabled: isTopLevelRouteFocused(route),
                        drawerActiveTintColor: t.primaryForeground,
                        drawerActiveBackgroundColor: t.primary,
                        drawerInactiveTintColor: t.foreground,
                        drawerItemStyle: { borderRadius: radii.drawer, marginVertical: 2 },
                        overlayColor: t.scrim,
                        drawerStyle: { backgroundColor: t.card },
                        drawerContentContainerStyle: {
                            paddingTop: DRAWER_CONTENT_SPACING,
                            paddingBottom: DRAWER_CONTENT_SPACING,
                            paddingStart: DRAWER_CONTENT_SPACING,
                            paddingEnd: DRAWER_CONTENT_SPACING,
                        },
                        drawerLabelStyle: { fontFamily: fonts.emphasis, fontSize: 16 },
                        sceneStyle: { backgroundColor: t.background },
                    })}
                >
                    <Drawer.Screen
                        name="Feed"
                        component={FeedStack}
                        options={{
                            drawerLabel: PARITY_COPY.feed.title,
                            drawerItemTestID: "drawer-item-feed",
                            drawerIcon: ({ color, focused }) => (
                                <Newspaper color={color} size={24} strokeWidth={focused ? 2.5 : 2} />
                            ),
                        }}
                    />
                    <Drawer.Screen
                        name="Home"
                        component={HomeStack}
                        options={{
                            drawerLabel: PARITY_COPY.billOfTheMonth.title,
                            drawerItemTestID: "drawer-item-home",
                            drawerIcon: ({ color, focused }) => (
                                <Bookmark color={color} size={24} strokeWidth={focused ? 2.5 : 2} />
                            ),
                        }}
                    />
                    <Drawer.Screen
                        name="Bills"
                        component={BillsStack}
                        options={{
                            drawerLabel: "Bills",
                            drawerItemTestID: "drawer-item-bills",
                            drawerIcon: ({ color, focused }) => (
                                <FileText color={color} size={24} strokeWidth={focused ? 2.5 : 2} />
                            ),
                        }}
                    />
                    <Drawer.Screen
                        name="Legislators"
                        component={LegislatorsStack}
                        options={{
                            drawerLabel: "Legislators",
                            drawerItemTestID: "drawer-item-legislators",
                            drawerIcon: ({ color, focused }) => (
                                <Users color={color} size={24} strokeWidth={focused ? 2.5 : 2} />
                            ),
                        }}
                    />
                    <Drawer.Screen
                        name="Orgs"
                        component={OrgsStack}
                        options={{
                            drawerLabel: "Organizations",
                            drawerItemTestID: "drawer-item-orgs",
                            drawerIcon: ({ color, focused }) => (
                                <Building2 color={color} size={24} strokeWidth={focused ? 2.5 : 2} />
                            ),
                        }}
                    />
                    <Drawer.Screen
                        name="Profile"
                        component={ProfileStack}
                        options={{
                            drawerLabel: "Profile",
                            drawerItemTestID: "drawer-item-profile",
                            drawerIcon: ({ color, focused }) => (
                                <User color={color} size={24} strokeWidth={focused ? 2.5 : 2} />
                            ),
                        }}
                    />
                    {/* @lat: [[mobile-admin-area#The drawer entry]] */}
                    {user?.is_sway_admin === true ? (
                        <Drawer.Screen
                            name="Admin"
                            component={AdminStack}
                            options={{
                                drawerLabel: "Admin",
                                drawerItemTestID: "drawer-item-admin",
                                drawerIcon: ({ color, focused }) => (
                                    <ShieldCheck color={color} size={24} strokeWidth={focused ? 2.5 : 2} />
                                ),
                            }}
                        />
                    ) : null}
                </Drawer.Navigator>
            </SafeAreaView>
        </View>
    );
};

export default AppDrawer;
