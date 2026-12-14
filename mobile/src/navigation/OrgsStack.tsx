// @lat: [[mobile-tab-navigation-architecture#LegislatorsStack and OrgsStack]]
import React from "react";
import { createNativeStackNavigator } from "@react-navigation/native-stack";

import OrgsListScreen from "../screens/OrgsListScreen";
import OrgDetailScreen from "../screens/OrgDetailScreen";
import { useThemeStyles } from "../theme/useThemeStyles";
import { navigatorScreenOptions, pushedScreenOptions } from "./headerOptions";
import type { OrgsStackParamList } from "./types";

const Stack = createNativeStackNavigator<OrgsStackParamList>();

export default function OrgsStack() {
    const { colors, colorScheme } = useThemeStyles();
    return (
        <Stack.Navigator screenOptions={navigatorScreenOptions(colorScheme, colors)}>
            <Stack.Screen name="OrgsList" component={OrgsListScreen} />
            <Stack.Screen
                name="OrgDetail"
                component={OrgDetailScreen}
                options={pushedScreenOptions(colorScheme, "Organizations", colors)}
            />
        </Stack.Navigator>
    );
}
