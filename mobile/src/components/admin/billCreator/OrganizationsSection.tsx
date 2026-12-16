// @lat: [[mobile-bill-creator#Sections#The organizations section]]
import React, { useMemo, useRef, useState } from "react";
import { Alert, Image, Switch, TextInput, View } from "react-native";
import { Text } from "../../ui/Text";
import * as DocumentPicker from "expo-document-picker";

import { directUpload } from "../../../api/directUpload";
import { GENERIC_ERROR_MESSAGE } from "../../../api/errors";
import { Routes } from "../../../api/routes";
import { Pressable } from "../../ui/Pressable";
import { useAdminMutation } from "../../../hooks/admin/useAdminMutation";
import type { BillCreatorTabProps } from "../../../hooks/admin/useBillCreator";

interface CreatorOrganizationPosition {
    id: number;
    bill_id: number;
    support: string | null;
    summary: string | null;
}

interface CreatorOrganization {
    id: number;
    name: string;
    icon_url: string | null;
    sway_locale_id?: number | null;
    bill_count?: number;
    membership_count?: number;
    follower_count?: number;
    positions?: CreatorOrganizationPosition[];
}

interface OrganizationRow {
    value: number;
    label: string;
    support: string;
    summary: string;
    icon_url: string | null;
    icon_signed_id?: string;
    remove_icon?: boolean;
    scope?: "global" | "local";
}

type OrganizationRowError = Partial<Record<keyof OrganizationRow, string | null>>;

const FOR = "FOR";
const AGAINST = "AGAINST";
const ABSTAIN = "ABSTAIN";

const SUPPORT_LABELS: Record<string, string> = { [FOR]: "For", [AGAINST]: "Against", [ABSTAIN]: "Abstain" };

const UNSAVED_BILL_MESSAGE = "Save the bill before saving organizations.";
const SAVED_MESSAGE = "Supporting/Opposing Arguments Saved";
const REFUSAL_FALLBACK = "Error Saving Supporting/Opposing Arguments";

const normalizeName = (name: string) => name.replace(/\s+/g, " ").trim();

const toRow = (organization: CreatorOrganization, billId: number | null): OrganizationRow => {
    const position = organization.positions?.find((p) => p.bill_id === billId);
    return {
        value: organization.id,
        label: organization.name,
        scope: organization.sway_locale_id === null ? "global" : "local",
        support: position?.support ?? FOR,
        summary: position?.summary ?? "",
        icon_url: organization.icon_url ?? null,
    };
};

const rowErrorsFrom = (fieldErrors: Record<string, unknown> | null): (OrganizationRowError | undefined)[] =>
    Array.isArray(fieldErrors?.organizations) ? (fieldErrors.organizations as OrganizationRowError[]) : [];

// @lat: [[mobile-bill-creator#Sections#The draft positions section#The organizations section on this tab]]
const mergeRefreshedRows = (
    rows: OrganizationRow[],
    previousRows: OrganizationRow[],
    refreshedRows: OrganizationRow[],
) => {
    const previous = new Set(previousRows);
    const refreshedById = new Map(refreshedRows.map((row) => [row.value, row]));
    const knownIds = new Set([...previousRows, ...rows].map((row) => row.value));
    return [
        ...rows.flatMap((row) => {
            if (!previous.has(row)) return [row];
            const refreshed = refreshedById.get(row.value);
            return refreshed ? [refreshed] : [];
        }),
        ...refreshedRows.filter((row) => !knownIds.has(row.value)),
    ];
};

export default function OrganizationsSection(props: BillCreatorTabProps) {
    return <OrganizationEditor key={`organizations-${props.billId}`} {...props} />;
}

function OrganizationEditor({ billId, data, refresh, refreshing }: BillCreatorTabProps) {
    const bill = data.bill as { organizations?: CreatorOrganization[] } | undefined;
    const organizations = bill?.organizations;
    const tabKey = typeof data.tab_key === "string" ? data.tab_key : "positions";

    const [persisted, setPersisted] = useState(() => ({
        organizations,
        rows: (organizations ?? []).map((organization) => toRow(organization, billId)),
    }));
    const [rows, setRows] = useState(persisted.rows);
    const [query, setQuery] = useState("");
    const [open, setOpen] = useState(false);
    const [formMessage, setFormMessage] = useState<string | null>(null);
    const [saved, setSaved] = useState(false);
    const [saving, setSaving] = useState(false);
    const [waitingForSavedProps, setWaitingForSavedProps] = useState(false);
    const editingBlocked = saving || (waitingForSavedProps && refreshing === true);
    if (!editingBlocked && organizations !== persisted.organizations) {
        const refreshedRows = (organizations ?? []).map((organization) => toRow(organization, billId));
        setPersisted({ organizations, rows: refreshedRows });
        setRows(waitingForSavedProps ? refreshedRows : mergeRefreshedRows(rows, persisted.rows, refreshedRows));
    }
    if (waitingForSavedProps && !editingBlocked) {
        setWaitingForSavedProps(false);
    }
    const [uploadingCount, setUploadingCount] = useState(0);
    const nextTempId = useRef(-1);
    const { run, errorMessage, fieldErrors } = useAdminMutation<unknown>("post", Routes.adminOrganizations(tabKey));

    const positionIdOf = (organizationId: number) =>
        bill?.organizations
            ?.find((organization) => organization.id === organizationId)
            ?.positions?.find((position) => position.bill_id === billId)?.id;

    const options = useMemo(
        () => ((data.organizations ?? []) as CreatorOrganization[]).map((organization) => toRow(organization, null)),
        [data.organizations],
    );
    const normalizedQuery = normalizeName(query);

    const matches = useMemo(() => {
        const selectedIds = new Set(rows.map((row) => row.value));
        const lower = normalizedQuery.toLowerCase();
        return options.filter((option) => !selectedIds.has(option.value) && option.label.toLowerCase().includes(lower));
    }, [options, rows, normalizedQuery]);

    const matchingScopes = new Set(
        [...rows, ...options]
            .filter((row) => normalizeName(row.label).toLowerCase() === normalizedQuery.toLowerCase())
            .map((row) => row.scope ?? "local"),
    );
    const canCreate = normalizedQuery.length > 0 && matchingScopes.size === 0;
    const separateScope = matchingScopes.size === 1 ? (matchingScopes.has("global") ? "local" : "global") : undefined;
    const createLabel = separateScope ? `Create separate ${separateScope} organization` : `Create “${normalizedQuery}”`;

    const updateRow = (value: number, change: Partial<OrganizationRow>) => {
        setSaved(false);
        setRows((current) => current.map((row) => (row.value === value ? { ...row, ...change } : row)));
    };

    const appendRow = (row: OrganizationRow) => {
        setSaved(false);
        setRows((current) => [...current, row]);
        setQuery("");
        setOpen(false);
    };

    const createRow = () => {
        appendRow({
            value: nextTempId.current--,
            label: normalizedQuery,
            scope: separateScope,
            support: FOR,
            summary: "",
            icon_url: null,
        });
    };

    const submitSearch = () => {
        if (editingBlocked || matches.length > 1) return;
        if (matches.length === 1) {
            appendRow(matches[0]);
        } else if (canCreate) {
            createRow();
        }
    };

    const save = async (confirmed = false) => {
        if (editingBlocked || uploadingCount > 0) return;
        if (
            !confirmed &&
            rows.some((row) => row.value > 0 && row.scope === "global" && (row.icon_signed_id || row.remove_icon))
        ) {
            Alert.alert("Change global icons?", "This changes the selected icons in every locale.", [
                { text: "Cancel", style: "cancel" },
                { text: "Confirm", onPress: () => void save(true) },
            ]);
            return;
        }
        setSaved(false);
        if (billId === null) {
            setFormMessage(UNSAVED_BILL_MESSAGE);
            return;
        }
        setFormMessage(null);
        setSaving(true);
        try {
            const response = await run({
                bill_id: billId,
                organizations: rows.map(
                    ({ value, label, support, summary, icon_url, icon_signed_id, remove_icon, scope }) => ({
                        value,
                        label,
                        support,
                        summary,
                        icon_url,
                        ...(value < 0 && scope ? { scope } : {}),
                        ...(remove_icon ? { remove_icon } : {}),
                        ...(confirmed && scope === "global" ? { confirm_shared_change: true } : {}),
                        ...(icon_signed_id ? { icon_signed_id } : {}),
                    }),
                ),
            });
            if (response !== undefined) {
                setRows((current) =>
                    current.map((row) =>
                        row.icon_signed_id || row.remove_icon
                            ? { ...row, icon_signed_id: undefined, remove_icon: false }
                            : row,
                    ),
                );
                setSaved(true);
                setWaitingForSavedProps(true);
                await refresh();
            }
        } finally {
            setSaving(false);
        }
    };

    const removeRow = (value: number) => {
        setSaved(false);
        setRows((current) => current.filter((row) => row.value !== value));
        void refresh();
    };

    const saveBusy = editingBlocked || uploadingCount > 0;
    const rowErrors = errorMessage === null ? [] : rowErrorsFrom(fieldErrors);
    const shownError = formMessage ?? (errorMessage === null ? undefined : errorMessage || REFUSAL_FALLBACK);

    return (
        <View testID="admin-organizations" className="px-4">
            <Text className="mb-2 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                Organizations (optional)
            </Text>
            <TextInput
                testID="admin-organizations-search"
                value={query}
                editable={!editingBlocked}
                placeholder="Search or create an organization..."
                accessibilityLabel="Search or create an organization"
                onChangeText={(text) => {
                    setQuery(text);
                    setOpen(true);
                }}
                onFocus={() => setOpen(true)}
                onSubmitEditing={submitSearch}
                returnKeyType="done"
                className="rounded-md border border-border-light bg-input-light px-4 py-3 font-open-sans-light text-foreground-light dark:border-border-dark dark:bg-input-dark dark:text-foreground-dark"
                style={{ minHeight: 44 }}
            />
            {open && !editingBlocked ? (
                <View className="mt-1">
                    {matches.map((option) => (
                        <Pressable
                            key={option.value}
                            testID={`admin-organizations-option-${option.value}`}
                            variant="ghost"
                            accessibilityLabel={`Add ${option.label} (${option.scope === "global" ? "Global" : "Local"})`}
                            onPress={() => appendRow(option)}
                            className="items-start"
                        >
                            <Text className="text-sm font-open-sans-light text-foreground-light dark:text-foreground-dark">
                                {option.label} ({option.scope === "global" ? "Global" : "Local"})
                            </Text>
                        </Pressable>
                    ))}
                    {canCreate || separateScope ? (
                        <Pressable
                            testID={
                                separateScope ? "admin-organizations-create-separate" : "admin-organizations-create"
                            }
                            variant="ghost"
                            accessibilityLabel={createLabel}
                            onPress={createRow}
                            className="items-start"
                        >
                            <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                                {createLabel}
                            </Text>
                        </Pressable>
                    ) : null}
                </View>
            ) : null}
            <Text className="mb-4 mt-2 text-xs font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                Local organizations can take positions in this bill’s locale. Global organizations can take positions in
                every locale.
            </Text>
            {rows.length === 0 ? (
                <Text className="mb-4 text-sm italic font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                    No organizations selected yet — add one above.
                </Text>
            ) : (
                rows.map((row, index) => (
                    <OrganizationRowCard
                        key={row.value}
                        index={index}
                        row={row}
                        billId={billId}
                        impact={(data.organizations as CreatorOrganization[] | undefined)?.find(
                            (candidate) => candidate.id === row.value,
                        )}
                        error={rowErrors[index]}
                        disabled={editingBlocked}
                        onUploading={(uploading) => setUploadingCount((count) => count + (uploading ? 1 : -1))}
                        tabKey={tabKey}
                        positionId={positionIdOf(row.value)}
                        onChange={(change) => updateRow(row.value, change)}
                        onRenamed={refresh}
                        onRemoved={() => removeRow(row.value)}
                    />
                ))
            )}
            {shownError ? (
                <Text
                    testID="admin-organizations-error"
                    className="mb-3 text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
                >
                    {shownError}
                </Text>
            ) : null}
            {saved ? (
                <Text
                    testID="admin-organizations-saved"
                    className="mb-3 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark"
                >
                    {SAVED_MESSAGE}
                </Text>
            ) : null}
            <Pressable
                testID="admin-organizations-save"
                variant="default"
                disabled={saveBusy}
                accessibilityLabel="Save Supporting/Opposing Arguments"
                onPress={() => void save()}
            >
                <Text className="text-sm font-open-sans-semibold text-primary-foreground-light dark:text-primary-foreground-dark">
                    {saveBusy ? "Saving..." : "Save Supporting/Opposing Arguments"}
                </Text>
            </Pressable>
        </View>
    );
}

interface OrganizationRowCardProps {
    index: number;
    row: OrganizationRow;
    billId: number | null;
    impact?: CreatorOrganization;
    error?: OrganizationRowError;
    disabled: boolean;
    onUploading: (uploading: boolean) => void;
    tabKey: string;
    positionId: number | undefined;
    onChange: (change: Partial<OrganizationRow>) => void;
    onRenamed: () => void;
    onRemoved: () => void;
}

function RowError({ testID, message }: { testID: string; message?: string | null }) {
    if (!message) return null;
    return (
        <Text
            testID={testID}
            className="mt-1 text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
        >
            {message}
        </Text>
    );
}

function OrganizationRowCard({
    index,
    row,
    billId,
    impact,
    error,
    disabled,
    onUploading,
    tabKey,
    positionId,
    onChange,
    onRenamed,
    onRemoved,
}: OrganizationRowCardProps) {
    const testID = `admin-organizations-row-${index}`;
    const canRename = row.value > 0;
    const global = row.scope === "global";
    const [globalDraft, setGlobalDraft] = useState(global);
    const scopeChanged = globalDraft !== global;
    const [renaming, setRenaming] = useState(false);
    const [nameDraft, setNameDraft] = useState(row.label);
    const rename = useAdminMutation<unknown>("patch", Routes.adminOrganization(row.value));
    const removal = useAdminMutation<unknown>("delete", Routes.adminOrganizationBillPosition(positionId ?? 0, tabKey));
    const [uploadingIcon, setUploadingIcon] = useState(false);
    const [iconError, setIconError] = useState<string | null>(null);
    const busy = disabled || rename.loading || removal.loading || uploadingIcon;

    const chooseIcon = async () => {
        const picked = await DocumentPicker.getDocumentAsync({ type: "image/*", copyToCacheDirectory: true });
        const asset = picked.canceled ? undefined : picked.assets[0];
        if (!asset) return;
        setIconError(null);
        setUploadingIcon(true);
        onUploading(true);
        try {
            const signedId = await directUpload({
                uri: asset.uri,
                filename: asset.name,
                contentType: asset.mimeType ?? "application/octet-stream",
            });
            onChange({ icon_signed_id: signedId, icon_url: asset.uri, remove_icon: false });
        } catch (e: unknown) {
            setIconError(e instanceof Error ? e.message : GENERIC_ERROR_MESSAGE);
        } finally {
            setUploadingIcon(false);
            onUploading(false);
        }
    };

    const startRename = () => {
        setGlobalDraft(global);
        setNameDraft(row.label);
        setRenaming(true);
    };

    const saveRename = async (confirmed = false) => {
        const name = nameDraft.trim();
        if (name === "" || (name === row.label && !scopeChanged)) {
            setRenaming(false);
            return;
        }
        if (!confirmed && (scopeChanged || global)) {
            Alert.alert(
                "Update organization?",
                `${impact?.bill_count ?? 0} linked bills, ${impact?.membership_count ?? 0} memberships and ${impact?.follower_count ?? 0} people tracking this organization. This change applies to all uses.`,
                [
                    { text: "Cancel", style: "cancel" },
                    { text: "Confirm", onPress: () => void saveRename(true) },
                ],
            );
            return;
        }
        const scope = globalDraft ? "global" : "local";
        const response = await rename.run({
            name,
            ...(scopeChanged && { scope, bill_id: billId }),
            ...(confirmed && { confirm_shared_change: true }),
        });
        if (response !== undefined) {
            onChange({ label: name, scope });
            setRenaming(false);
            onRenamed();
        }
    };

    const remove = async () => {
        if (positionId !== undefined && (await removal.run()) === undefined) return;
        onRemoved();
    };

    const confirmRemove = () => {
        Alert.alert("Remove organization?", `Remove ${row.label} from this bill? Its position is unpublished.`, [
            { text: "Keep", style: "cancel" },
            { text: "Remove", style: "destructive", onPress: () => void remove() },
        ]);
    };

    const scopeSwitch = (
        <View className="flex-row items-center gap-2">
            <Switch
                accessibilityLabel="Global"
                value={canRename ? globalDraft : global}
                onValueChange={(checked) =>
                    canRename ? setGlobalDraft(checked) : onChange({ scope: checked ? "global" : "local" })
                }
                disabled={busy}
            />
            <Text className="font-open-sans-semibold text-foreground-light dark:text-foreground-dark">Global</Text>
        </View>
    );

    return (
        <View testID={testID} className="mb-4 rounded-lg border border-border-light p-4 dark:border-border-dark">
            {renaming ? (
                <View>
                    <TextInput
                        testID={`${testID}-rename-input`}
                        value={nameDraft}
                        onChangeText={setNameDraft}
                        editable={!busy}
                        accessibilityLabel={`Rename ${row.label}`}
                        className="rounded-md border border-border-light bg-input-light px-4 py-3 font-open-sans-light text-foreground-light dark:border-border-dark dark:bg-input-dark dark:text-foreground-dark"
                        style={{ minHeight: 44 }}
                    />
                    <Text className="mt-1 text-xs font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                        {globalDraft ? "Available in every locale." : "Available only in this bill’s locale."} A rename
                        affects every linked bill.
                    </Text>
                    {scopeSwitch}
                    <View className="mt-2 flex-row gap-2">
                        <Pressable
                            testID={`${testID}-rename-save`}
                            variant="default"
                            disabled={busy}
                            accessibilityLabel={`Save new name for ${row.label}`}
                            onPress={() => void saveRename()}
                        >
                            <Text className="text-sm font-open-sans-semibold text-primary-foreground-light dark:text-primary-foreground-dark">
                                {rename.loading ? "Saving..." : scopeChanged ? "Save changes" : "Save name"}
                            </Text>
                        </Pressable>
                        <Pressable
                            testID={`${testID}-rename-cancel`}
                            variant="ghost"
                            disabled={busy}
                            accessibilityLabel={`Cancel renaming ${row.label}`}
                            onPress={() => setRenaming(false)}
                        >
                            <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                                Cancel
                            </Text>
                        </Pressable>
                    </View>
                    <RowError testID={`${testID}-rename-error`} message={rename.errorMessage} />
                </View>
            ) : (
                <View className="flex-row items-center justify-between gap-2">
                    <Text className="flex-1 text-base font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                        {row.label}
                    </Text>
                    {canRename ? (
                        <Pressable
                            testID={`${testID}-rename`}
                            variant="ghost"
                            disabled={busy}
                            accessibilityLabel={`Rename ${row.label}`}
                            onPress={startRename}
                        >
                            <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                                Edit name or scope
                            </Text>
                        </Pressable>
                    ) : null}
                </View>
            )}
            {canRename ? (
                <Text className="text-sm font-open-sans-light text-foreground-light dark:text-foreground-dark">
                    {global ? "Global" : "Local"}
                </Text>
            ) : (
                scopeSwitch
            )}
            <RowError testID={`${testID}-label-error`} message={error?.label} />

            <Text className="mt-3 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                Icon
            </Text>
            <View className="mt-1 flex-row items-center gap-3">
                <View className="h-14 w-14 items-center justify-center overflow-hidden rounded-lg border border-border-light dark:border-border-dark">
                    {row.icon_url ? (
                        <Image
                            source={{ uri: row.icon_url }}
                            accessibilityLabel={`${row.label} icon`}
                            resizeMode="contain"
                            style={{ width: 56, height: 56 }}
                        />
                    ) : (
                        <Text className="text-xs font-open-sans-semibold text-muted-foreground-light dark:text-muted-foreground-dark">
                            No icon
                        </Text>
                    )}
                </View>
                <Pressable
                    testID={`${testID}-icon-upload`}
                    variant="outline"
                    disabled={busy}
                    accessibilityLabel={`${row.icon_url ? "Update" : "Add"} icon for ${row.label}`}
                    onPress={() => void chooseIcon()}
                >
                    <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                        {uploadingIcon ? "Uploading..." : row.icon_url ? "Update icon" : "Add icon"}
                    </Text>
                </Pressable>
                {row.icon_url ? (
                    <Pressable
                        testID={`${testID}-icon-remove`}
                        variant="ghost"
                        disabled={busy}
                        accessibilityLabel={`Remove icon for ${row.label}`}
                        onPress={() => onChange({ icon_signed_id: undefined, icon_url: null, remove_icon: true })}
                    >
                        <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                            Remove
                        </Text>
                    </Pressable>
                ) : null}
            </View>
            <RowError testID={`${testID}-icon-upload-error`} message={iconError} />
            <RowError testID={`${testID}-icon-error`} message={error?.icon_url} />

            <Text className="mt-3 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                Position
            </Text>
            <View className="mt-1 flex-row items-center gap-3">
                <Switch
                    testID={`${testID}-support`}
                    value={row.support === FOR}
                    disabled={disabled}
                    onValueChange={(isFor) => onChange({ support: isFor ? FOR : AGAINST })}
                    accessibilityLabel={`${row.label} support`}
                />
                <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                    {SUPPORT_LABELS[row.support] ?? row.support}
                </Text>
            </View>
            <RowError testID={`${testID}-support-error`} message={error?.support} />

            <Text className="mt-3 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                {`${row.label} position summary`}
            </Text>
            <TextInput
                testID={`${testID}-summary`}
                value={row.summary}
                onChangeText={(summary) => onChange({ summary })}
                editable={!disabled}
                multiline
                numberOfLines={6}
                accessibilityLabel={`${row.label} position summary`}
                className={`mt-1 rounded-md border px-4 py-3 bg-input-light dark:bg-input-dark font-open-sans-light text-foreground-light dark:text-foreground-dark ${
                    error?.summary
                        ? "border-destructive-light dark:border-destructive-dark"
                        : "border-border-light dark:border-border-dark"
                }`}
                style={{ minHeight: 120, textAlignVertical: "top" }}
            />
            <Text className="mt-1 text-xs font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                {`${row.label}’s opinion of the bill (markdown supported).`}
            </Text>
            <RowError testID={`${testID}-summary-error`} message={error?.summary} />

            <Pressable
                testID={`${testID}-remove`}
                variant="outline"
                disabled={busy}
                accessibilityLabel={`Remove ${row.label}`}
                onPress={confirmRemove}
                className="mt-4"
            >
                <Text className="text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                    {removal.loading ? "Removing..." : "Remove organization"}
                </Text>
            </Pressable>
            <RowError testID={`${testID}-remove-error`} message={removal.errorMessage} />
        </View>
    );
}
