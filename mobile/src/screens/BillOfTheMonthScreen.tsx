// @lat: [[user-vote-submission#Mobile bill screen refresh]]
import React, { useCallback, useEffect, useRef, useState } from "react";
import { ScrollView, RefreshControl, View } from "react-native";
import { Text } from "../components/ui/Text";
import { DrawerActions, useNavigation, type NavigationProp, type ParamListBase } from "@react-navigation/native";

import { useBill } from "../hooks/useBill";
import { useBootstrap } from "../hooks/useBootstrap";
import { useCastUserVote } from "../hooks/useCastUserVote";
import { useFocusedSync } from "../hooks/useFocusedSync";
import { useSession } from "../hooks/useSession";
import BrandHeader from "../components/BrandHeader";
import { BillScreenTabs, type BillScreenTabsBill, type BillScreenTabsBillScore } from "../components/BillScreenTabs";
import type { OrgPosition } from "../components/OrgPositionsSection";
import { SwayLocalePickerSheet } from "../components/SwayLocalePickerSheet";
import { EmptyState } from "../components/ui/EmptyState";
import { SkeletonCard } from "../components/SkeletonCard";
import { OfflineBanner } from "../components/OfflineBanner";
import { VoteButton, type UserVoteChoice } from "../components/VoteButton";
import { Pressable } from "../components/ui/Pressable";
import { PARITY_COPY } from "../../../app/frontend/sway_constants/parityCopy";
import type { BillDiffSummary, PublicTestimonyCounts } from "../types/bill";
import type { PreviewVoteDraft } from "./PreviewVoteScreen";
import { billHeadline } from "../utils/billTitle";
import type { DistrictRef } from "../utils/districtVotes";
import { Locale, resolveSelectedLocaleId } from "../utils/locale";

interface NavLike {
    navigate: (route: string, params?: Record<string, unknown>) => void;
}

interface Props {
    navigation?: NavLike;
    onContinueWithPreviewVote?: (vote: PreviewVoteDraft) => void;
}

type UserVoteRecord = { support?: "for" | "against" | "FOR" | "AGAINST" | null } | null;

type LocaleRef = { id: number; name: string; generic_portal_urls?: string[] };

interface BodyProps {
    botm: Record<string, unknown>;
    bootstrapLoading: boolean;
    refreshBootstrap: (swayLocaleId?: number) => void | Promise<unknown>;
    swayLocales: Locale[];
    currentLocale: Locale | null;
    swayLocaleSlug: string;
    genericPortalUrls?: string[];
    onLocaleSelect: (id: number) => void;
    onContinueWithPreviewVote?: Props["onContinueWithPreviewVote"];
}

const BillOfTheMonthBody: React.FC<BodyProps> = ({
    botm,
    bootstrapLoading,
    refreshBootstrap,
    swayLocales,
    currentLocale,
    swayLocaleSlug,
    genericPortalUrls,
    onLocaleSelect,
    onContinueWithPreviewVote,
}) => {
    const nav = useNavigation();
    // @lat: [[mobile-bill-detail-and-bill-of-the-month-screens#BillOfTheMonthScreen's data source quirks]]
    const bill = useBill(botm.id as number);
    const { refresh: refreshBill } = bill;
    const { isAuthenticated } = useSession();
    const isPreview = onContinueWithPreviewVote !== undefined;
    const [previewChoice, setPreviewChoice] = useState<UserVoteChoice>(null);

    const refetchDetail = useCallback(() => {
        void refreshBill();
    }, [refreshBill]);

    // @lat: [[bill-page-polling-props-rationale#Mobile: useFocusedSync on BillDetailScreen and BillOfTheMonthScreen]]
    useFocusedSync({ refresh: refetchDetail, pollMs: 15000, enabled: !isPreview });

    const [pullRefreshing, setPullRefreshing] = useState(false);
    useEffect(() => {
        if (!bootstrapLoading && !bill.loading) setPullRefreshing(false);
    }, [bootstrapLoading, bill.loading]);
    const handlePullRefresh = useCallback(() => {
        setPullRefreshing(true);
        void refreshBootstrap();
        refetchDetail();
    }, [refreshBootstrap, refetchDetail]);

    const timerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
    const handleVoted = useCallback(() => {
        if (timerRef.current) clearTimeout(timerRef.current);
        timerRef.current = setTimeout(() => {
            void refreshBootstrap();
            refetchDetail();
        }, 1500);
    }, [refreshBootstrap, refetchDetail]);
    useEffect(
        () => () => {
            if (timerRef.current) clearTimeout(timerRef.current);
        },
        [],
    );

    const detail = bill.data as Record<string, unknown> | null;
    const billPayload = {
        ...botm,
        ...((detail?.bill ?? {}) as Record<string, unknown>),
    } as unknown as BillScreenTabsBill;
    const sponsor = (detail?.sponsor ?? null) as { full_name?: string } | null;
    const userVote = isPreview
        ? null
        : ((detail ? (detail.user_vote ?? null) : (botm.user_vote ?? null)) as UserVoteRecord);
    const billScore = (detail?.bill_score ?? null) as BillScreenTabsBillScore | null;
    const organizations = (detail?.organizations ?? []) as OrgPosition[];
    const readerDistricts = (detail?.districts ?? []) as DistrictRef[];
    const publicTestimonyCounts = (detail?.public_testimony_counts ?? null) as PublicTestimonyCounts | null;
    const billDiffSummary = (detail?.bill_diff_summary ?? null) as BillDiffSummary | null;
    const sponsorId = billPayload.legislator_id;
    const previewTitle = billHeadline(billPayload.title);
    const previewVotePanel = onContinueWithPreviewVote && (
        <View className="gap-3">
            <Text
                className="text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark"
                accessibilityRole="header"
            >
                {PARITY_COPY.votePanel.title}
            </Text>
            {billPayload.active === true ? (
                <>
                    <View className="flex-row gap-3">
                        <VoteButton
                            preview
                            userVote={previewChoice}
                            billTitle={previewTitle}
                            label="For"
                            onPress={() => setPreviewChoice("for")}
                        />
                        <VoteButton
                            preview
                            userVote={previewChoice}
                            billTitle={previewTitle}
                            label="Against"
                            onPress={() => setPreviewChoice("against")}
                        />
                    </View>
                    <Text className="text-sm font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                        Sign in to review and submit your choice.
                    </Text>
                    {previewChoice && (
                        <Pressable
                            testID="preview-vote-continue"
                            onPress={() =>
                                onContinueWithPreviewVote({
                                    billId: billPayload.id,
                                    title: previewTitle,
                                    support: previewChoice,
                                })
                            }
                        >
                            <Text className="font-open-sans-semibold text-primary-foreground-light dark:text-primary-foreground-dark">
                                Continue to sign in
                            </Text>
                        </Pressable>
                    )}
                </>
            ) : (
                <Text className="text-sm font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                    {PARITY_COPY.votePanel.archivedBill}
                </Text>
            )}
        </View>
    );

    return (
        <ScrollView
            testID="botm-scroll"
            contentContainerStyle={{ padding: 16, gap: 16, paddingBottom: 32 }}
            refreshControl={<RefreshControl refreshing={pullRefreshing} onRefresh={handlePullRefresh} />}
        >
            {/* @lat: [[locale-name-is-derived#Mobile SwayLocalePickerSheet edge margin toggle]] */}
            <SwayLocalePickerSheet
                locales={swayLocales}
                currentLocale={currentLocale as Locale}
                onSelect={onLocaleSelect}
                withHoriztonalMargin={false}
            />
            {/* @lat: [[user-vote-submission#Mobile bill screen refresh]] */}
            <BillScreenTabs
                bill={billPayload}
                sponsor={sponsor}
                userVote={userVote}
                billScore={billScore}
                organizations={organizations}
                readerDistricts={readerDistricts}
                swayLocaleSlug={swayLocaleSlug}
                genericPortalUrls={genericPortalUrls}
                publicTestimonyCounts={publicTestimonyCounts}
                billDiffSummary={billDiffSummary}
                isSignedIn={!isPreview && isAuthenticated}
                detailLoaded={detail !== null}
                detailError={bill.error}
                onRetry={refetchDetail}
                onVoted={handleVoted}
                onNavigateToLegislators={() => nav.getParent()?.navigate("Legislators" as never)}
                onNavigateToBills={() => nav.getParent()?.navigate("Bills" as never)}
                onSponsorPress={
                    !isPreview && sponsorId != null
                        ? () =>
                              nav
                                  .getParent<NavigationProp<ParamListBase>>()
                                  ?.navigate("Legislators", { screen: "LegislatorDetail", params: { id: sponsorId } })
                        : undefined
                }
                previewVotePanel={previewVotePanel}
                hero
                heroTestID="botm-hero"
                summariesTestID="botm-summaries"
            />
        </ScrollView>
    );
};

export default function BillOfTheMonthScreen({ onContinueWithPreviewVote }: Props) {
    const nav = useNavigation();
    // @lat: [[mobile-bill-detail-and-bill-of-the-month-screens#BillOfTheMonthScreen's data source quirks]]
    const { bootstrap, loading, error, refetch: refreshBootstrap, selectedSwayLocaleId } = useBootstrap();
    const { isOnline, isResolved } = useCastUserVote();
    const isPreview = onContinueWithPreviewVote !== undefined;

    const bootstrapExt = bootstrap as unknown as Record<string, unknown> | null;
    const botm = (bootstrapExt?.bill_of_the_month as Record<string, unknown> | null) ?? null;
    const swayLocales = (bootstrapExt?.sway_locales as LocaleRef[] | undefined) ?? [];
    const effectiveSelectedLocaleId = resolveSelectedLocaleId(selectedSwayLocaleId, swayLocales);
    // @lat: [[locale-name-is-derived#Client-side bootstrap locale type narrowing]]
    const currentLocale =
        (effectiveSelectedLocaleId != null ? swayLocales.find((l) => l.id === effectiveSelectedLocaleId) : undefined) ??
        (bootstrapExt?.locale as LocaleRef | null) ??
        null;
    const botmLocaleId = typeof botm?.sway_locale_id === "number" ? botm.sway_locale_id : undefined;
    const loadedLocaleId =
        botmLocaleId ?? (typeof bootstrap?.locale?.id === "number" ? bootstrap.locale.id : undefined);
    const billLocale =
        (botmLocaleId != null ? swayLocales.find((l) => l.id === botmLocaleId) : undefined) ??
        bootstrap?.locale ??
        null;
    const swayLocaleSlug = billLocale?.name ?? "";
    const genericPortalUrls =
        billLocale?.generic_portal_urls ??
        (billLocale == null || billLocale.id === bootstrap?.locale?.id
            ? bootstrap?.locale?.generic_portal_urls
            : undefined);

    const refetch = useCallback(() => {
        void refreshBootstrap();
    }, [refreshBootstrap]);

    // @lat: [[bill-page-polling-props-rationale#Mobile: useFocusedSync on BillDetailScreen and BillOfTheMonthScreen]]
    useFocusedSync({ refresh: refetch, pollMs: 15000, enabled: !isPreview });

    // @lat: [[sway-locale-id-param-cookie-guard#Mobile: BillOfTheMonthScreen's locale picker]]
    const handleLocaleSelect = useCallback(
        (id: number) => {
            void refreshBootstrap(id);
        },
        [refreshBootstrap],
    );

    const openDrawer = isPreview ? undefined : () => nav.dispatch(DrawerActions.openDrawer());

    const localeMismatchLoading =
        loading &&
        loadedLocaleId != null &&
        effectiveSelectedLocaleId != null &&
        effectiveSelectedLocaleId !== loadedLocaleId;

    if ((loading && !botm) || localeMismatchLoading) {
        return (
            <View className="flex-1 bg-dominant-light dark:bg-dominant-dark" testID="botm-loading">
                {!isOnline && isResolved ? <OfflineBanner /> : null}
                <BrandHeader
                    title={PARITY_COPY.billOfTheMonth.title}
                    testID="botm-brand-header"
                    onMenuPress={openDrawer}
                />
                <View className="p-4">
                    <SkeletonCard />
                    <View className="h-3" />
                    <SkeletonCard />
                </View>
            </View>
        );
    }

    const localeMismatchSettled =
        !loading &&
        loadedLocaleId != null &&
        effectiveSelectedLocaleId != null &&
        effectiveSelectedLocaleId !== loadedLocaleId;

    if (localeMismatchSettled) {
        return (
            <View className="flex-1 bg-dominant-light dark:bg-dominant-dark" testID="botm-empty-container">
                {!isOnline && isResolved ? <OfflineBanner /> : null}
                <BrandHeader
                    title={PARITY_COPY.billOfTheMonth.title}
                    testID="botm-brand-header"
                    onMenuPress={openDrawer}
                />
                <View className="pt-3">
                    <SwayLocalePickerSheet
                        locales={swayLocales as Locale[]}
                        currentLocale={currentLocale as Locale}
                        onSelect={handleLocaleSelect}
                    />
                </View>
                <EmptyState
                    testID="botm-locale-mismatch"
                    title={PARITY_COPY.bill.detailError}
                    ctaLabel={PARITY_COPY.legislators.historyRetry}
                    onCtaPress={() => void refreshBootstrap(effectiveSelectedLocaleId ?? undefined)}
                />
            </View>
        );
    }

    if (!botm || !botm.title) {
        return (
            <View className="flex-1 bg-dominant-light dark:bg-dominant-dark" testID="botm-empty-container">
                {!isOnline && isResolved ? <OfflineBanner /> : null}
                <BrandHeader
                    title={PARITY_COPY.billOfTheMonth.title}
                    testID="botm-brand-header"
                    onMenuPress={openDrawer}
                />
                <View className="pt-3">
                    <SwayLocalePickerSheet
                        locales={swayLocales as Locale[]}
                        currentLocale={currentLocale as Locale}
                        onSelect={handleLocaleSelect}
                    />
                </View>
                {isPreview && error ? (
                    <EmptyState
                        title={PARITY_COPY.bill.detailError}
                        ctaLabel={PARITY_COPY.legislators.historyRetry}
                        onCtaPress={refetch}
                        testID="botm-preview-error"
                    />
                ) : (
                    <EmptyState title={PARITY_COPY.billOfTheMonth.empty} testID="botm-empty" />
                )}
            </View>
        );
    }

    return (
        <View className="flex-1 bg-dominant-light dark:bg-dominant-dark" testID="botm-screen">
            {!isOnline && isResolved ? <OfflineBanner /> : null}
            <BrandHeader title={PARITY_COPY.billOfTheMonth.title} testID="botm-brand-header" onMenuPress={openDrawer} />
            <BillOfTheMonthBody
                key={botm.id as number}
                botm={botm}
                bootstrapLoading={loading}
                refreshBootstrap={refreshBootstrap}
                swayLocales={swayLocales as Locale[]}
                currentLocale={currentLocale as Locale | null}
                swayLocaleSlug={swayLocaleSlug}
                genericPortalUrls={genericPortalUrls}
                onLocaleSelect={handleLocaleSelect}
                onContinueWithPreviewVote={onContinueWithPreviewVote}
            />
        </View>
    );
}
