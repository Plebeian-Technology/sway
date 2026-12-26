import type { CancelToken } from "@inertiajs/core";
import { router, usePage, usePoll } from "@inertiajs/react";
import { useEffect, useRef, useState, type Dispatch, type SetStateAction } from "react";

import { useDebouncedUrlSearch } from "app/frontend/hooks/useDebouncedUrlSearch";
import { useSwayLocale, useSwayLocales } from "app/frontend/hooks/useSwayLocales";
import { localeLabelFor, toFormattedLocaleName } from "app/frontend/sway_utils";
import OrganizationCard from "app/frontend/components/organizations/OrganizationCard";
import SwayLocalePicker from "app/frontend/components/locales/SwayLocalePicker";
import { Input } from "app/frontend/components/ui/input";
import { Label } from "app/frontend/components/ui/label";
import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";
import { sway } from "sway";

interface IAppliedFilters {
    locale_id?: string | null;
    sway_locale_id?: string | null;
    org_search?: string | null;
}

interface IProps {
    organizations: sway.IPublicOrganization[];
    applied_filters?: IAppliedFilters;
    user_follows?: sway.IOrganizationFollowPageProps["user_follows"];
    user_follow_prefs?: sway.IOrganizationFollowPageProps["user_follow_prefs"];
    current_user_org_defaults?: sway.IOrganizationFollowPageProps["current_user_org_defaults"];
    is_member_of_org_ids?: sway.IOrganizationFollowPageProps["is_member_of_org_ids"];
    org_position_taken?: boolean;
}

// @lat: [[bill-page-polling-props-rationale#BillOfTheMonth.tsx]]
const DIRECTORY_PROPS = [
    "organizations",
    "user_follows",
    "user_follow_prefs",
    "current_user_org_defaults",
    "is_member_of_org_ids",
    "org_position_taken",
    "applied_filters",
];

// @lat: [[public-organizations-endpoint#Why the name search waits for a locale switch]]
const useDirectoryNavigation = (
    discardQueuedDraft: () => void,
    setMutationVisitId: Dispatch<SetStateAction<string | null>>,
) => {
    const filterVisitId = useRef<string | null>(null);
    const activePolls = useRef(new Set<CancelToken>());

    usePoll(
        15000,
        () => {
            let cancelToken: CancelToken | undefined;
            return {
                only: DIRECTORY_PROPS,
                onBefore: () => filterVisitId.current === null,
                onCancelToken: (token: CancelToken) => {
                    cancelToken = token;
                    activePolls.current.add(token);
                },
                onFinish: () => {
                    if (cancelToken) activePolls.current.delete(cancelToken);
                },
            };
        },
        { background: "pause" },
    );

    useEffect(() => {
        const polls = activePolls.current;
        const cancelPolls = () => polls.forEach((token) => token.cancel());
        const offBefore = router.on("before", (event) => {
            const { visit } = event.detail;
            if (!event.defaultPrevented && !visit.async && !visit.prefetch) discardQueuedDraft();
        });
        const offStart = router.on("start", ({ detail: { visit } }) => {
            if (visit.async || visit.prefetch || visit.method === "query") return;
            if (visit.method !== "get") {
                setMutationVisitId(visit.id);
                return;
            }
            if (visit.url.pathname !== window.location.pathname || visit.url.origin !== window.location.origin) return;

            filterVisitId.current = visit.id;
            cancelPolls();
        });
        const offFinish = router.on("finish", ({ detail: { visit } }) => {
            if (filterVisitId.current === visit.id) filterVisitId.current = null;
            setMutationVisitId((activeId) => (activeId === visit.id ? null : activeId));
        });

        return () => {
            offBefore();
            offStart();
            offFinish();
            filterVisitId.current = null;
            cancelPolls();
        };
    }, [discardQueuedDraft, setMutationVisitId]);
};

const Organizations: React.FC<IProps> = ({
    organizations,
    applied_filters,
    user_follows,
    user_follow_prefs,
    current_user_org_defaults,
    is_member_of_org_ids,
    org_position_taken = false,
}) => {
    const { sway_locales, options } = useSwayLocales();
    const [swayLocale, getSwayLocale, pendingSwayLocaleId] = useSwayLocale();
    const [mutationVisitId, setMutationVisitId] = useState<string | null>(null);
    const isWriting = mutationVisitId !== null;
    // @lat: [[public-organizations-endpoint#What a signed-out reader is never sent]]
    const { props } = usePage<sway.IPageProps>();
    const isSignedIn = Boolean(props.user?.id);
    const appliedSearch = applied_filters?.org_search;
    const appliedSwayLocaleId = applied_filters?.sway_locale_id ?? applied_filters?.locale_id;
    // @lat: [[public-organizations-endpoint#Why the name search waits for a locale switch]]
    const {
        value: searchValue,
        onChange: searchOrganizations,
        applyDraftToParams,
        discardQueuedDraft,
    } = useDebouncedUrlSearch({
        param: "org_search",
        committedValue: appliedSearch ?? "",
        updateParams: (params) => {
            const explicitSwayLocaleId = params.getAll("sway_locale_id").at(-1)?.trim();
            const legacySwayLocaleId = params.getAll("locale_id").at(-1)?.trim();
            if (appliedSwayLocaleId && !explicitSwayLocaleId && !legacySwayLocaleId) {
                params.set("sway_locale_id", appliedSwayLocaleId);
            }
        },
        only: DIRECTORY_PROPS,
        errorTitle: "Could not search the organizations.",
        paused: pendingSwayLocaleId !== undefined || isWriting,
        discardDraftOnFailure: true,
    });
    useDirectoryNavigation(discardQueuedDraft, setMutationVisitId);

    // @lat: [[public-organizations-endpoint#Why the name search waits for a locale switch]]
    const switchSwayLocale = (id: number) => {
        let discardCarriedDraft: (() => void) | undefined;
        const restoreSearch = () => discardCarriedDraft?.();
        getSwayLocale(id, {
            updateParams: (params) => {
                discardCarriedDraft = applyDraftToParams(params);
            },
            preserveState: true,
            onCancel: restoreSearch,
            onError: restoreSearch,
            onNetworkError: restoreSearch,
        });
    };

    // @lat: [[public-organizations-endpoint#Why the web list defaults to the current locale and JSON does not]]
    const selectedSwayLocaleId = appliedSwayLocaleId ? Number(appliedSwayLocaleId) : swayLocale?.id;
    const selectedSwayLocale =
        swayLocale?.id === selectedSwayLocaleId
            ? swayLocale
            : sway_locales.find((locale) => locale.id === selectedSwayLocaleId);
    const pickerValue = (pendingSwayLocaleId ?? selectedSwayLocaleId)?.toString();
    const pickerOptions =
        pickerValue !== undefined && !options.some(({ value }) => String(value) === pickerValue)
            ? [{ label: "Locale outside your list", value: pickerValue, disabled: true }, ...options]
            : options;

    const orgs = organizations ?? [];
    const searchTerm = appliedSearch ?? "";
    const count = orgs.length;
    const localeLabel = selectedSwayLocale ? toFormattedLocaleName(selectedSwayLocale.name) : "this locale";
    const emptyMessage = searchTerm
        ? `No organizations match "${searchTerm}".`
        : PARITY_COPY.orgs.noneFound(localeLabel);
    // @lat: [[public-organizations-endpoint#Why the name search escapes its own wildcards]]
    const [searchStatus, setSearchStatus] = useState({
        searchTerm,
        count,
        localeId: selectedSwayLocaleId,
        message: "",
    });
    const localeChanged = !Object.is(searchStatus.localeId, selectedSwayLocaleId);
    if (localeChanged || searchStatus.searchTerm !== searchTerm || searchStatus.count !== count) {
        const shown = `${count} ${count === 1 ? "organization" : "organizations"} shown in ${localeLabel}`;
        const localeResults = count > 0 ? `${shown}.` : emptyMessage;
        let message = "";
        if (searchTerm) {
            message = count > 0 ? `${shown} for "${searchTerm}".` : `${localeLabel}. ${emptyMessage}`;
        } else if (searchStatus.searchTerm) {
            message = `Search cleared. ${localeResults}`;
        } else if (localeChanged) {
            message = localeResults;
        }
        setSearchStatus({ searchTerm, count, localeId: selectedSwayLocaleId, message });
    }

    return (
        <div className="space-y-6">
            <div className="space-y-2">
                <h1 className="text-2xl font-black">Organizations</h1>
                <p className="text-sm text-muted-foreground">{PARITY_COPY.orgs.subtitle}</p>
                {/* @lat: [[organization-affiliation-labels#Organization affiliation labels#Organization pages say whether the organization takes part]] */}
                <p className="text-sm text-muted-foreground">{PARITY_COPY.orgs.listNotice}</p>
            </div>

            <div className="flex items-center gap-3 rounded-xl border border-border bg-surface-2 px-4 py-3">
                <Label htmlFor="organizations-locale" className="shrink-0">
                    Locale
                </Label>
                <SwayLocalePicker
                    id="organizations-locale"
                    options={pickerOptions}
                    value={pickerValue}
                    onChange={switchSwayLocale}
                    disabled={isWriting}
                    className="min-w-0 flex-1"
                />
            </div>

            <div className="space-y-2">
                <Label htmlFor="organizations-search">Search organizations</Label>
                <Input
                    id="organizations-search"
                    type="search"
                    placeholder="Organization name"
                    value={searchValue}
                    onChange={(event) => searchOrganizations(event.target.value)}
                />
            </div>

            <output aria-live="polite" aria-atomic="true" className="sr-only">
                {searchStatus.message}
            </output>

            {orgs.length ? (
                <div className="space-y-4">
                    {orgs.map((organization) => {
                        const followId = user_follows?.[organization.id] ?? null;
                        const isMember = (is_member_of_org_ids ?? []).includes(organization.id);
                        const followPrefs = user_follow_prefs?.[organization.id];
                        const isMuted = followPrefs?.muted ?? false;

                        // @lat: [[locale-name-is-derived#Why localeLabelFor takes a fallback slug]]
                        return (
                            <OrganizationCard
                                key={organization.id}
                                organization={organization}
                                swayLocaleLabel={localeLabelFor(
                                    sway_locales,
                                    organization.sway_locale_id,
                                    organization.sway_locale_slug,
                                )}
                                followId={isSignedIn ? followId : undefined}
                                isMember={isMember}
                                isMuted={isMuted}
                                isSignedIn={isSignedIn}
                                masterEnabled={org_position_taken}
                                followPrefs={isSignedIn ? followPrefs : undefined}
                                orgDefaults={isSignedIn ? current_user_org_defaults : undefined}
                            />
                        );
                    })}
                </div>
            ) : (
                <p
                    data-testid="public-organizations-empty"
                    className="rounded-xl border-neo border-dashed border-border-strong bg-surface-2 px-4 py-8 text-center text-sm text-muted-foreground"
                >
                    {emptyMessage}
                </p>
            )}
        </div>
    );
};

export default Organizations;
