// @lat: [[mobile-bill-creator#The bill picker]]
import React, { useMemo, useState } from "react";
import { ActivityIndicator, FlatList, RefreshControl, TextInput, View } from "react-native";
import { Text } from "../../../components/ui/Text";
import { useNavigation } from "@react-navigation/native";
import type { NativeStackNavigationProp } from "@react-navigation/native-stack";

import BillCreatorSwayLocalePicker from "../../../components/admin/billCreator/BillCreatorSwayLocalePicker";
import { EmptyState } from "../../../components/ui/EmptyState";
import { Plus, Search } from "lucide-react-native";
import { Pressable } from "../../../components/ui/Pressable";
import { useThemeStyles } from "../../../theme/useThemeStyles";
import { ListRow } from "../../../components/ui/ListRow";
import { useBillCreatorSwayLocaleId } from "../../../hooks/admin/useBillCreatorSwayLocaleId";
import { useBillPicker } from "../../../hooks/admin/useBillPicker";
import type { AdminStackParamList } from "../../../navigation/types";

export default function BillPickerScreen() {
    const swayLocaleId = useBillCreatorSwayLocaleId();
    return <BillList key={swayLocaleId} />;
}

function BillList() {
    const { colors, fonts } = useThemeStyles();
    const navigation = useNavigation<NativeStackNavigationProp<AdminStackParamList>>();
    const { bills, loading, error, refresh } = useBillPicker();
    const [query, setQuery] = useState("");

    const matches = useMemo(() => {
        const needle = query.trim().toLowerCase();
        if (!bills || needle === "") return bills;
        return bills.filter(
            (bill) => bill.external_id.toLowerCase().includes(needle) || bill.title.toLowerCase().includes(needle),
        );
    }, [bills, query]);

    const rows = error || !matches ? [] : matches;
    return (
        <FlatList
            testID="admin-bill-picker-screen"
            className="flex-1 bg-dominant-light dark:bg-dominant-dark"
            contentContainerStyle={{ padding: 16, paddingBottom: 32 }}
            contentInsetAdjustmentBehavior="automatic"
            automaticallyAdjustKeyboardInsets
            keyboardDismissMode="on-drag"
            keyboardShouldPersistTaps="handled"
            refreshControl={
                <RefreshControl
                    refreshing={loading && bills !== null}
                    onRefresh={() => {
                        void refresh();
                    }}
                    accessibilityLabel="Pull to refresh the bills"
                />
            }
            data={rows}
            keyExtractor={(item) => String(item.id)}
            ListHeaderComponent={
                <View style={{ gap: 16, paddingBottom: 12 }}>
                    <BillCreatorSwayLocalePicker />
                    {matches && !error ? (
                        <>
                            <Pressable
                                testID="admin-bill-picker-new"
                                size="lg"
                                accessibilityLabel="New bill"
                                onPress={() => navigation.navigate("AdminBillCreator", { billId: null })}
                            >
                                <View style={{ flexDirection: "row", alignItems: "center", gap: 8 }}>
                                    <Plus accessible={false} color={colors.accentForeground} size={20} />
                                    <Text
                                        style={{
                                            fontFamily: fonts.emphasis,
                                            fontSize: 17,
                                            color: colors.accentForeground,
                                        }}
                                    >
                                        New bill
                                    </Text>
                                </View>
                            </Pressable>
                            <View
                                testID="admin-bill-picker-search"
                                style={{
                                    flexDirection: "row",
                                    alignItems: "center",
                                    gap: 8,
                                    paddingHorizontal: 12,
                                    borderRadius: 12,
                                    backgroundColor: colors.surface2,
                                }}
                            >
                                <Search accessible={false} color={colors.mutedForeground} size={19} />
                                <TextInput
                                    testID="admin-bill-picker-search-input"
                                    accessibilityLabel="Search by bill number or title"
                                    placeholder="Bill number or title"
                                    placeholderTextColor={colors.mutedForeground}
                                    clearButtonMode="while-editing"
                                    returnKeyType="search"
                                    autoCorrect={false}
                                    autoCapitalize="none"
                                    style={{
                                        flex: 1,
                                        minHeight: 48,
                                        fontSize: 16,
                                        fontFamily: fonts.regular,
                                        color: colors.foreground,
                                    }}
                                    value={query}
                                    onChangeText={setQuery}
                                />
                            </View>
                        </>
                    ) : null}
                </View>
            }
            ListEmptyComponent={
                error ? (
                    <EmptyState title={error.message} testID="admin-bill-picker-error" />
                ) : matches === null ? (
                    <ActivityIndicator testID="admin-bill-picker-loading" className="py-12" />
                ) : (
                    <EmptyState title={query.trim() ? "No bills match your search." : "No bills yet."} compact />
                )
            }
            renderItem={({ item, index }) => (
                <View
                    style={{
                        overflow: "hidden",
                        borderTopLeftRadius: index === 0 ? 12 : 0,
                        borderTopRightRadius: index === 0 ? 12 : 0,
                        borderBottomLeftRadius: index === rows.length - 1 ? 12 : 0,
                        borderBottomRightRadius: index === rows.length - 1 ? 12 : 0,
                    }}
                >
                    <ListRow
                        testID={`admin-bill-picker-bill-${item.id}`}
                        label={item.external_id}
                        description={item.title}
                        accessibilityLabel={`${item.external_id}, ${item.title}`}
                        onPress={() => navigation.navigate("AdminBillCreator", { billId: item.id })}
                    />
                </View>
            )}
        />
    );
}
