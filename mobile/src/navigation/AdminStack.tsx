// @lat: [[mobile-admin-area#The admin stack]]
import React from "react";
import { createNativeStackNavigator } from "@react-navigation/native-stack";

import AdminHubScreen from "../screens/admin/AdminHubScreen";
import BillCreatorScreen from "../screens/admin/billCreator/BillCreatorScreen";
import BillPickerScreen from "../screens/admin/billCreator/BillPickerScreen";
import BillSummaryReportScreen from "../screens/admin/BillSummaryReportScreen";
import BillSummaryReportsScreen from "../screens/admin/BillSummaryReportsScreen";
import CategoriesScreen from "../screens/admin/CategoriesScreen";
import LegislationProxyScreen from "../screens/admin/LegislationProxyScreen";
import LlmSettingsScreen from "../screens/admin/LlmSettingsScreen";
import LocalesScreen from "../screens/admin/LocalesScreen";
import PartnerReportScreen from "../screens/admin/PartnerReportScreen";
import PartnerReportsScreen from "../screens/admin/PartnerReportsScreen";
import PipelineRunsScreen from "../screens/admin/PipelineRunsScreen";
import RegistrationFunnelScreen from "../screens/admin/RegistrationFunnelScreen";
import SharedAddressesScreen from "../screens/admin/SharedAddressesScreen";
import SystemPromptsScreen from "../screens/admin/SystemPromptsScreen";
import UserAddressChangesScreen from "../screens/admin/UserAddressChangesScreen";
import { useThemeStyles } from "../theme/useThemeStyles";
import { navigatorScreenOptions, pushedScreenOptions } from "./headerOptions";
import type { AdminStackParamList } from "./types";

const Stack = createNativeStackNavigator<AdminStackParamList>();

export default function AdminStack() {
    const { colors, colorScheme } = useThemeStyles();
    const fromHub = pushedScreenOptions(colorScheme, "Admin", colors);
    return (
        <Stack.Navigator screenOptions={navigatorScreenOptions(colorScheme, colors)}>
            <Stack.Screen name="AdminHub" component={AdminHubScreen} />
            <Stack.Screen name="AdminSharedAddresses" component={SharedAddressesScreen} options={fromHub} />
            <Stack.Screen name="AdminUserAddressChanges" component={UserAddressChangesScreen} options={fromHub} />
            <Stack.Screen name="AdminSystemPrompts" component={SystemPromptsScreen} options={fromHub} />
            <Stack.Screen name="AdminLocales" component={LocalesScreen} options={fromHub} />
            <Stack.Screen name="AdminCategories" component={CategoriesScreen} options={fromHub} />
            <Stack.Screen name="AdminLlmSettings" component={LlmSettingsScreen} options={fromHub} />
            <Stack.Screen name="AdminBillSummaryReports" component={BillSummaryReportsScreen} options={fromHub} />
            <Stack.Screen
                name="AdminBillSummaryReport"
                component={BillSummaryReportScreen}
                options={pushedScreenOptions(colorScheme, "Reports", colors)}
            />
            <Stack.Screen name="AdminPartnerReports" component={PartnerReportsScreen} options={fromHub} />
            <Stack.Screen
                name="AdminPartnerReport"
                component={PartnerReportScreen}
                options={pushedScreenOptions(colorScheme, "Partners", colors)}
            />
            <Stack.Screen name="AdminRegistrationFunnel" component={RegistrationFunnelScreen} options={fromHub} />
            <Stack.Screen
                name="AdminPipelineRuns"
                component={PipelineRunsScreen}
                options={{ ...fromHub, headerTitle: "Pipeline runs" }}
            />
            <Stack.Screen name="AdminLegislationProxy" component={LegislationProxyScreen} options={fromHub} />
            <Stack.Screen
                name="AdminBillPicker"
                component={BillPickerScreen}
                options={{ ...fromHub, headerTitle: "Bill Creator" }}
            />
            <Stack.Screen
                name="AdminBillCreator"
                component={BillCreatorScreen}
                options={({ route }) => ({
                    ...pushedScreenOptions(
                        colorScheme,
                        route.params.fromPipelineRuns ? "Pipeline runs" : "Bills",
                        colors,
                    ),
                    headerTitle: "Bill Creator",
                })}
            />
        </Stack.Navigator>
    );
}
