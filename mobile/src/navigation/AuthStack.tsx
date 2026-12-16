// @lat: [[mobile-auth-and-onboarding-flow#AuthStack]]
import React from "react";
import { createNativeStackNavigator } from "@react-navigation/native-stack";
import { SafeAreaView } from "react-native-safe-area-context";

import AuthScreen from "../screens/AuthScreen";
import BillOfTheMonthScreen from "../screens/BillOfTheMonthScreen";
import DeviceUnsupportedScreen from "../screens/DeviceUnsupportedScreen";
import type { PreviewVoteDraft } from "../screens/PreviewVoteScreen";
import type { AuthStackParamList } from "./types";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";

const Stack = createNativeStackNavigator<AuthStackParamList>();

export default function AuthStack({
    onContinueWithPreviewVote,
}: {
    onContinueWithPreviewVote: (vote: PreviewVoteDraft) => void;
}) {
    return (
        <SafeAreaView
            className="flex-1 bg-dominant-light dark:bg-dominant-dark"
            edges={["top", "bottom", "left", "right"]}
        >
            <Stack.Navigator screenOptions={{ headerShown: false }}>
                <Stack.Screen name="Auth" component={AuthScreen} />
                <Stack.Screen name="DeviceUnsupported" component={DeviceUnsupportedScreen} />
                <Stack.Screen
                    name="PreviewSway"
                    options={{ headerShown: true, title: PARITY_COPY.auth.passkeyPanel.previewSway }}
                >
                    {({ navigation }) => (
                        <BillOfTheMonthScreen
                            onContinueWithPreviewVote={(vote) => {
                                onContinueWithPreviewVote(vote);
                                navigation.goBack();
                            }}
                        />
                    )}
                </Stack.Screen>
            </Stack.Navigator>
        </SafeAreaView>
    );
}
