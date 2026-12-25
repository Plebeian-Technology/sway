// @lat: [[mobile-tab-navigation-architecture#ProfileStack]]
import React from "react";
import { createNativeStackNavigator } from "@react-navigation/native-stack";

import ProfileScreen from "../screens/ProfileScreen";
import AddressScreen from "../screens/AddressScreen";
import NotificationPrefsScreen from "../screens/NotificationPrefsScreen";
import PasskeyManagementScreen from "../screens/PasskeyManagementScreen";
import DeleteAccountScreen from "../screens/DeleteAccountScreen";
import MembershipsListScreen from "../screens/MembershipsListScreen";
import MembershipDetailScreen from "../screens/MembershipDetailScreen";
import MembershipInviteConfirmScreen from "../screens/MembershipInviteConfirmScreen";
import { useThemeStyles } from "../theme/useThemeStyles";
import { navigatorScreenOptions, pushedScreenOptions } from "./headerOptions";
import type { ProfileStackParamList } from "./types";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";

const Stack = createNativeStackNavigator<ProfileStackParamList>();

export default function ProfileStack() {
    const { colors, colorScheme } = useThemeStyles();
    const profileTitle = PARITY_COPY.profile.title;
    const fromProfile = pushedScreenOptions(colorScheme, profileTitle, colors);
    const fromPrevious = { ...fromProfile, headerBackTitle: undefined };
    return (
        <Stack.Navigator screenOptions={navigatorScreenOptions(colorScheme, colors)}>
            {/* @lat: [[mobile-tab-navigation-architecture#ProfileStack#Why the main profile screen is named "ProfileHub"]] */}
            <Stack.Screen name="ProfileHub" component={ProfileScreen} options={{ title: profileTitle }} />
            <Stack.Screen
                name="Address"
                component={AddressScreen}
                options={{ ...fromPrevious, title: PARITY_COPY.profile.rows.address }}
            />
            <Stack.Screen
                name="NotificationPrefs"
                component={NotificationPrefsScreen}
                options={{ ...fromProfile, title: PARITY_COPY.profile.rows.notificationPrefs }}
            />
            <Stack.Screen
                name="PasskeyManagement"
                component={PasskeyManagementScreen}
                options={{ ...fromPrevious, title: PARITY_COPY.profile.rows.passkeyManagement }}
            />
            <Stack.Screen
                name="DeleteAccount"
                component={DeleteAccountScreen}
                options={{ ...fromProfile, title: PARITY_COPY.profile.rows.deleteAccount }}
            />
            <Stack.Screen
                name="MembershipsList"
                component={MembershipsListScreen}
                options={{ ...fromPrevious, title: "Memberships" }}
            />
            <Stack.Screen
                name="MembershipDetail"
                component={MembershipDetailScreen}
                options={{ ...fromPrevious, title: "Membership" }}
            />
            <Stack.Screen
                name="MembershipInviteConfirm"
                component={MembershipInviteConfirmScreen}
                options={{ ...fromPrevious, title: "Invitation" }}
            />
        </Stack.Navigator>
    );
}
