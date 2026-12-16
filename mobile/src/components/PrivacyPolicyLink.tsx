import { Linking } from "react-native";
import { NativePressable as Pressable } from "./ui/NativePressable";
import { Text } from "./ui/Text";

export default function PrivacyPolicyLink() {
    return (
        <Pressable
            accessibilityRole="link"
            className="min-h-11 self-center justify-center px-4"
            onPress={() => void Linking.openURL("https://sway.vote/privacy")}
        >
            <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark underline">
                Privacy Policy
            </Text>
        </Pressable>
    );
}
