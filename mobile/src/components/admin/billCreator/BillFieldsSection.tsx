// @lat: [[mobile-bill-creator#Sections#The bill fields section]]
import React, { useEffect, useRef, useState } from "react";
import { Linking, StyleSheet, TextInput, View } from "react-native";
import { Check, ChevronDown, ChevronUp } from "lucide-react-native";
import { useThemeStyles } from "../../../theme/useThemeStyles";
import { Text } from "../../ui/Text";

import { apiClient } from "../../../api/client";
import { Routes } from "../../../api/routes";
import { Markdown } from "../../Markdown";
import { FormField } from "../../ui/FormField";
import { Pressable } from "../../ui/Pressable";
import { useAdminMutation } from "../../../hooks/admin/useAdminMutation";
import { useBootstrap } from "../../../state/BootstrapContext";
import { toFormattedLocaleName, type Locale } from "../../../utils/locale";
import NewsEvidenceControls, { type EvidenceArticle, type NewsUsage } from "./NewsEvidenceControls";

export interface CreatorBill {
    id: number | null;
    external_id: string | null;
    external_version?: string | null;
    title: string | null;
    link?: string | null;
    chamber?: string | null;
    status?: string | null;
    active?: boolean | null;
    introduced_date_time_utc?: string | null;
    house_vote_date_time_utc?: string | null;
    senate_vote_date_time_utc?: string | null;
    legislator_id?: number | null;
    sway_locale_id?: number | null;
    summary?: string | null;
    vote?: {
        house_roll_call_vote_number?: number | string | null;
        senate_roll_call_vote_number?: number | string | null;
    } | null;
}

export interface CreatorLegislator {
    id: number;
    first_name: string;
    last_name: string;
    district?: { region_code: string; number: number } | null;
}

type CreatorLocale = Locale & { default_bill_chamber?: string | null; bill_chambers?: string[] | null };

interface Option {
    label: string;
    value: string;
}

interface Fields {
    sway_locale_id: string;
    external_id: string;
    external_version: string;
    title: string;
    link: string;
    legislator_id: string;
    chamber: string;
    status: string;
    introduced_date_time_utc: string;
    house_vote_date_time_utc: string;
    senate_vote_date_time_utc: string;
    house_roll_call_vote_number: string;
    senate_roll_call_vote_number: string;
    summary: string;
}

type DateFieldName = "introduced_date_time_utc" | "house_vote_date_time_utc" | "senate_vote_date_time_utc";

const DATE_FIELDS: DateFieldName[] = [
    "introduced_date_time_utc",
    "house_vote_date_time_utc",
    "senate_vote_date_time_utc",
];

const CHAMBER_OPTIONS: Option[] = [
    { label: "council", value: "council" },
    { label: "house", value: "house" },
    { label: "senate", value: "senate" },
];

const STATUS_OPTIONS: Option[] = [
    { label: "Committee", value: "committee" },
    { label: "Passed", value: "passed" },
    { label: "Failed", value: "failed" },
    { label: "Vetoed", value: "vetoed" },
];

const LOCALE_MESSAGE = "Please select a locale before saving.";

const REQUIRED_FIELDS: readonly [keyof Fields, string][] = [
    ["status", "Please select the bill status before saving."],
    ["chamber", "Please select the bill chamber before saving."],
    ["legislator_id", "Please select the bill sponsor before saving."],
];

const DATE_MESSAGE = "Enter the date as YYYY-MM-DD.";

const MARKDOWN_GUIDE_URL = "https://www.markdownguide.org/basic-syntax";

const asText = (value: string | number | null | undefined) =>
    value === null || value === undefined ? "" : String(value);

const asDateText = (value: string | null | undefined) => (value ? value.slice(0, 10) : "");

const isDateText = (text: string) => /^\d{4}-\d{2}-\d{2}$/.test(text) && !Number.isNaN(new Date(text).getTime());

const titleize = (text: string) =>
    text
        .toLowerCase()
        .split(" ")
        .filter(Boolean)
        .map((word) => word[0].toUpperCase() + word.slice(1))
        .join(" ");

const sponsorLabel = (legislator: CreatorLegislator) => {
    const name = `${titleize(legislator.last_name)}, ${titleize(legislator.first_name)}`;
    return legislator.district ? `${name} (${legislator.district.region_code} - ${legislator.district.number})` : name;
};

const fieldsFromBill = (bill: CreatorBill | undefined, locale: CreatorLocale | undefined): Fields => ({
    sway_locale_id: asText(bill?.sway_locale_id ?? locale?.id),
    external_id: asText(bill?.external_id).trim(),
    external_version: asText(bill?.external_version).trim(),
    title: asText(bill?.title).trim(),
    link: asText(bill?.link).trim(),
    legislator_id: asText(bill?.legislator_id),
    chamber: bill?.chamber || asText(locale?.default_bill_chamber),
    status: STATUS_OPTIONS.find((option) => option.value === bill?.status?.trim())?.value ?? "committee",
    introduced_date_time_utc: asDateText(bill?.introduced_date_time_utc),
    house_vote_date_time_utc: asDateText(bill?.house_vote_date_time_utc),
    senate_vote_date_time_utc: asDateText(bill?.senate_vote_date_time_utc),
    house_roll_call_vote_number: asText(bill?.vote?.house_roll_call_vote_number),
    senate_roll_call_vote_number: asText(bill?.vote?.senate_roll_call_vote_number),
    summary: asText(bill?.summary),
});

const firstMessage = (errors: Record<string, unknown> | null, name: string) => {
    const messages = errors?.[name];
    if (Array.isArray(messages)) return typeof messages[0] === "string" ? messages[0] : undefined;
    return typeof messages === "string" ? messages : undefined;
};

const publicationReasons = (errors: Record<string, unknown> | null) =>
    Array.isArray(errors?.errors) ? errors.errors.filter((reason): reason is string => typeof reason === "string") : [];

interface SummaryFieldProps {
    value: string;
    onChange: (value: string) => void;
    disabled: boolean;
    errors: string[];
}

// @lat: [[mobile-bill-creator#Sections#The bill fields section#The summary field]]
const SummaryField = ({ value, onChange, disabled, errors }: SummaryFieldProps) => (
    <View testID="admin-bill-fields-summary" className="mb-4">
        <Text className="mb-1 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
            Sway Bill Summary *
        </Text>
        <Text className="mb-2 text-xs font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
            {"Sway's short summary of the bill's contents."}
        </Text>
        <TextInput
            testID="admin-bill-fields-summary-input"
            accessibilityLabel="Sway Bill Summary"
            multiline
            textAlignVertical="top"
            value={value}
            onChangeText={onChange}
            editable={!disabled}
            className="min-h-48 rounded-md border border-border-light dark:border-border-dark bg-input-light dark:bg-input-dark p-3 font-open-sans-light text-foreground-light dark:text-foreground-dark"
        />
        {errors.map((error, index) => (
            <Text
                key={`${index}-${error}`}
                testID={index === 0 ? "admin-bill-fields-summary-error" : `admin-bill-fields-summary-error-${index}`}
                className="mt-1 text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
            >
                {error}
            </Text>
        ))}
        <Pressable
            testID="admin-bill-fields-summary-guide"
            variant="ghost"
            accessibilityRole="link"
            onPress={() => void Linking.openURL(MARKDOWN_GUIDE_URL)}
        >
            <Text className="text-sm font-open-sans-semibold text-accent-light dark:text-accent-dark underline">
                Markdown Syntax Guide
            </Text>
        </Pressable>
        <View
            testID="admin-bill-fields-summary-preview"
            className="rounded-md border border-border-light dark:border-border-dark p-3"
        >
            <Markdown content={value} className="text-sm text-foreground-light dark:text-foreground-dark" />
        </View>
    </View>
);

interface ChoiceFieldProps {
    name: string;
    label: string;
    options: Option[];
    value: string;
    onChange: (value: string) => void;
    disabled?: boolean;
    error?: string;
}

const ChoiceField = ({ name, label, options, value, onChange, disabled = false, error }: ChoiceFieldProps) => {
    const { colors } = useThemeStyles();
    const [open, setOpen] = useState(false);
    const selected = options.find((option) => option.value === value);
    const testID = `admin-bill-fields-${name}`;

    return (
        <View testID={testID} className="mb-4">
            <Text className="mb-2 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                {label}
            </Text>
            <Pressable
                testID={`${testID}-toggle`}
                variant="ghost"
                style={{
                    backgroundColor: colors.input,
                    borderRadius: 6,
                    borderWidth: 1,
                    borderColor: error ? colors.destructive : open ? colors.ring : colors.border,
                    minHeight: 48,
                }}
                disabled={disabled}
                accessibilityLabel={`${label}, ${selected?.label ?? "not selected"}`}
                accessibilityState={{ expanded: open }}
                onPress={() => setOpen((isOpen) => !isOpen)}
            >
                <View style={styles.row}>
                    <Text className="flex-1 text-base font-open-sans text-foreground-light dark:text-foreground-dark">
                        {selected?.label ?? "Select…"}
                    </Text>
                    {disabled ? null : open ? (
                        <ChevronUp accessible={false} size={18} color={colors.mutedForeground} />
                    ) : (
                        <ChevronDown accessible={false} size={18} color={colors.mutedForeground} />
                    )}
                </View>
            </Pressable>
            {open
                ? options.map((option) => (
                      <Pressable
                          key={option.value}
                          testID={`${testID}-option-${option.value}`}
                          variant="ghost"
                          style={{
                              minHeight: 48,
                              borderBottomWidth: StyleSheet.hairlineWidth,
                              borderBottomColor: colors.border,
                              borderRadius: 0,
                          }}
                          accessibilityState={{ selected: option.value === value }}
                          onPress={() => {
                              onChange(option.value);
                              setOpen(false);
                          }}
                      >
                          <View style={styles.row}>
                              <Text className="flex-1 text-base font-open-sans text-foreground-light dark:text-foreground-dark">
                                  {option.label}
                              </Text>
                              {option.value === value ? (
                                  <Check accessible={false} color={colors.primary} size={19} />
                              ) : null}
                          </View>
                      </Pressable>
                  ))
                : null}
            {error ? (
                <Text
                    testID={`${testID}-error`}
                    className="mt-1 text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
                >
                    {error}
                </Text>
            ) : null}
        </View>
    );
};

const styles = StyleSheet.create({
    row: { flexDirection: "row", alignItems: "center", gap: 8, width: "100%" },
});

const FieldGroup = ({ title, children }: React.PropsWithChildren<{ title: string }>) => (
    <View className="mb-5 gap-2">
        <Text
            accessibilityRole="header"
            className="text-base font-heading text-foreground-light dark:text-foreground-dark"
        >
            {title}
        </Text>
        <View className="rounded-xl bg-card-light dark:bg-card-dark px-4 pt-4">{children}</View>
    </View>
);

function useDestinationSponsors(swayLocaleId: number | null) {
    const [attempt, setAttempt] = useState(0);
    const [roster, setRoster] = useState<{ swayLocaleId: number; legislators: CreatorLegislator[] | null } | null>(
        null,
    );
    useEffect(() => {
        setRoster(null);
        if (swayLocaleId === null) return;
        const controller = new AbortController();
        const path = Routes.adminBillCreatorTab(null, "creator", { sway_locale_id: swayLocaleId });
        const load = async () => {
            try {
                const data = await apiClient.get<{ legislators: CreatorLegislator[] }>(path, {
                    signal: controller.signal,
                });
                if (!controller.signal.aborted) setRoster({ swayLocaleId, legislators: data.legislators ?? [] });
            } catch {
                if (!controller.signal.aborted) setRoster({ swayLocaleId, legislators: null });
            }
        };
        void load();
        return () => controller.abort();
    }, [swayLocaleId, attempt]);

    const current = roster?.swayLocaleId === swayLocaleId ? roster : null;
    return {
        sponsors: current?.legislators ?? [],
        loadingSponsors: swayLocaleId !== null && !current,
        sponsorError: current && !current.legislators ? "Could not load sponsors." : undefined,
        retry: () => setAttempt((value) => value + 1),
    };
}

interface BillFieldsSectionProps {
    billId: number | null;
    bill: CreatorBill | undefined;
    legislators: CreatorLegislator[];
    newsArticles?: EvidenceArticle[];
    onSaved: (bill: CreatorBill) => void;
}

export default function BillFieldsSection({
    billId,
    bill,
    legislators,
    newsArticles = [],
    onSaved,
}: BillFieldsSectionProps) {
    const { bootstrap, selectedSwayLocaleId } = useBootstrap();
    const locales = (bootstrap?.sway_locales ?? []) as CreatorLocale[];
    const activeLocale =
        (selectedSwayLocaleId != null ? locales.find((locale) => locale.id === selectedSwayLocaleId) : undefined) ??
        ((bootstrap?.locale ?? undefined) as CreatorLocale | undefined);
    const [fields, setFields] = useState<Fields>(() => fieldsFromBill(bill, activeLocale));
    const prevActiveLocaleRef = useRef<CreatorLocale | undefined>(activeLocale);
    useEffect(() => {
        const prevLocale = prevActiveLocaleRef.current;
        if (prevLocale?.id === activeLocale?.id) return;
        prevActiveLocaleRef.current = activeLocale;
        if (billId !== null || !activeLocale) return;
        const nextChambers = activeLocale.bill_chambers ?? [];
        const nextDefault = asText(activeLocale.default_bill_chamber);
        const prevDefault = asText(prevLocale?.default_bill_chamber);
        setFields((current) => {
            const chamberValidForNext = Boolean(current.chamber) && nextChambers.includes(current.chamber);
            const nextChamber = chamberValidForNext && current.chamber !== prevDefault ? current.chamber : nextDefault;
            return {
                ...current,
                sway_locale_id: String(activeLocale.id),
                chamber: nextChamber,
                legislator_id: "",
            };
        });
    }, [billId, activeLocale]);
    const [formMessage, setFormMessage] = useState<string | null>(null);
    const [dateErrors, setDateErrors] = useState<Partial<Record<DateFieldName, string>>>({});
    const [saved, setSaved] = useState(false);
    const [newsUsage, setNewsUsage] = useState<NewsUsage>("none");
    const billSwayLocaleId = Number(fields.sway_locale_id);
    const movingBill = billId !== null && bill?.sway_locale_id != null && billSwayLocaleId !== bill.sway_locale_id;
    const { sponsors, loadingSponsors, sponsorError, retry } = useDestinationSponsors(
        movingBill ? billSwayLocaleId : null,
    );
    const override =
        selectedSwayLocaleId != null && selectedSwayLocaleId !== billSwayLocaleId ? billSwayLocaleId : undefined;
    const { run, loading, errorMessage, fieldErrors } = useAdminMutation<CreatorBill>(
        billId === null ? "post" : "patch",
        billId === null ? Routes.bills() : Routes.bill(billId, override),
    );

    const selectedLocale = locales.find((locale) => String(locale.id) === fields.sway_locale_id);
    const chambers = selectedLocale?.bill_chambers ?? [];
    const setField = (name: keyof Fields) => (value: string) => setFields((current) => ({ ...current, [name]: value }));

    const localeOptions = locales.map((locale) => ({
        label: toFormattedLocaleName(locale.name),
        value: String(locale.id),
    }));
    const sponsorOptions = (movingBill ? sponsors : legislators)
        .map((legislator) => ({ label: sponsorLabel(legislator), value: String(legislator.id) }))
        .sort((a, b) => a.label.localeCompare(b.label));

    const reasons = publicationReasons(fieldErrors);
    const errorFor = (name: string) => (reasons.length > 0 ? undefined : firstMessage(fieldErrors, name));

    const message = formMessage ?? (billId === null ? errorFor("sway_locale_id") : undefined) ?? errorMessage;
    const save = async () => {
        setSaved(false);
        if (!fields.sway_locale_id) {
            setFormMessage(LOCALE_MESSAGE);
            return;
        }
        const { legislator_id, ...otherFields } = fields;
        const sponsorId = Number(legislator_id);
        // @lat: [[legislation-ingestion#Declared fallback associations]]
        const sponsorOptional = !movingBill && billId !== null && bill?.id === billId && !bill.legislator_id;
        const validSponsor = sponsorId && (!movingBill || sponsors.some((sponsor) => sponsor.id === sponsorId));
        const requiredMessage = REQUIRED_FIELDS.find(([name]) =>
            name === "legislator_id" ? !sponsorOptional && !validSponsor : !fields[name],
        )?.[1];
        if (requiredMessage) {
            setFormMessage(requiredMessage);
            return;
        }
        const badDates = Object.fromEntries(
            DATE_FIELDS.filter((name) => fields[name] !== "" && !isDateText(fields[name])).map((name) => [
                name,
                DATE_MESSAGE,
            ]),
        );
        setDateErrors(badDates);
        if (Object.keys(badDates).length > 0) {
            setFormMessage(null);
            return;
        }
        setFormMessage(null);

        const dates = Object.fromEntries(
            DATE_FIELDS.map((name) => [name, fields[name] === "" ? null : new Date(fields[name]).toISOString()]),
        );
        const response = await run({
            ...otherFields,
            ...dates,
            sway_locale_id: billSwayLocaleId,
            ...(sponsorId ? { legislator_id: sponsorId } : {}),
            active: bill?.active ?? true,
            news_usage: newsUsage,
            source_uses: [],
        });
        if (response) {
            if (billId === null && prevActiveLocaleRef.current?.id !== billSwayLocaleId) return;
            setFields(fieldsFromBill(response, selectedLocale));
            setSaved(true);
            onSaved(response);
        }
    };

    const textField = (name: keyof Fields, label: string, disabled = false) => (
        <FormField
            testID={`admin-bill-fields-${name}`}
            label={label}
            value={fields[name]}
            onChangeText={setField(name)}
            error={dateErrors[name as DateFieldName] ?? errorFor(name)}
            disabled={loading || disabled}
            keyboardType={name === "link" ? "url" : name.endsWith("_roll_call_vote_number") ? "number-pad" : undefined}
            placeholder={DATE_FIELDS.includes(name as DateFieldName) ? "YYYY-MM-DD" : undefined}
        />
    );

    return (
        <View testID="admin-bill-fields" className="px-4">
            <FieldGroup title="Bill details">
                {billId !== null ? (
                    <ChoiceField
                        name="sway_locale_id"
                        label="Bill locale"
                        options={localeOptions}
                        value={fields.sway_locale_id}
                        onChange={(value) => {
                            if (value === fields.sway_locale_id) return;
                            const locale = locales.find((candidate) => String(candidate.id) === value);
                            setSaved(false);
                            setFormMessage(null);
                            setFields((current) => ({
                                ...current,
                                sway_locale_id: value,
                                chamber: asText(locale?.default_bill_chamber),
                                legislator_id: Number(value) === bill?.sway_locale_id ? asText(bill.legislator_id) : "",
                            }));
                        }}
                        error={errorFor("sway_locale_id")}
                    />
                ) : null}
                {textField("external_id", "Bill External Id")}
                {textField("external_version", "Bill External Version Number")}
                {textField("title", "Bill Title")}
                {textField("link", "Bill Link")}
            </FieldGroup>
            <FieldGroup title="Sponsor and status">
                <ChoiceField
                    key={fields.sway_locale_id}
                    name="legislator_id"
                    label="Legislator Sponsor"
                    options={sponsorOptions}
                    value={fields.legislator_id}
                    onChange={setField("legislator_id")}
                    disabled={movingBill && !sponsors.length}
                    error={sponsorError ?? errorFor("legislator_id")}
                />
                {sponsorError ? (
                    <Pressable className="mb-4" variant="outline" onPress={retry}>
                        <Text className="font-open-sans-semibold text-foreground-light dark:text-foreground-dark">
                            Retry loading sponsors
                        </Text>
                    </Pressable>
                ) : movingBill && !sponsors.length ? (
                    <Text className="mb-4 font-open-sans-light text-muted-foreground-light dark:text-muted-foreground-dark">
                        {loadingSponsors ? "Loading sponsors…" : "No active sponsors in this locale."}
                    </Text>
                ) : null}
                <ChoiceField
                    name="chamber"
                    label="Chamber"
                    options={CHAMBER_OPTIONS}
                    value={fields.chamber}
                    onChange={setField("chamber")}
                    disabled={chambers.length === 1}
                    error={errorFor("chamber")}
                />
                <ChoiceField
                    name="status"
                    label="Bill Status"
                    options={STATUS_OPTIONS}
                    value={fields.status}
                    onChange={setField("status")}
                    error={errorFor("status")}
                />
            </FieldGroup>
            <FieldGroup title="Dates and roll calls">
                {textField("introduced_date_time_utc", "Introduced On")}
                {textField("house_vote_date_time_utc", "House / Council Vote Date")}
                {textField(
                    "senate_vote_date_time_utc",
                    "Senate Vote Date",
                    chambers.length > 0 && !chambers.includes("senate"),
                )}
                {textField("house_roll_call_vote_number", "House Vote Roll Call Number")}
                {textField("senate_roll_call_vote_number", "Senate Vote Roll Call Number")}
            </FieldGroup>
            <View className="mb-4 rounded-xl bg-card-light dark:bg-card-dark px-4 pt-4">
                <SummaryField
                    value={fields.summary}
                    onChange={setField("summary")}
                    disabled={loading}
                    errors={reasons.length > 0 ? reasons : [errorFor("summary")].filter((error) => error !== undefined)}
                />
            </View>
            <NewsEvidenceControls
                summary={fields.summary}
                newsUsage={newsUsage}
                onChangeNewsUsage={setNewsUsage}
                articles={newsArticles}
                disabled={loading}
            />
            {message ? (
                <Text
                    testID="admin-bill-fields-error"
                    className="mb-3 text-sm font-open-sans-semibold text-destructive-light dark:text-destructive-dark"
                >
                    {message}
                </Text>
            ) : null}
            {saved ? (
                <Text
                    testID="admin-bill-fields-saved"
                    className="mb-3 text-sm font-open-sans-semibold text-foreground-light dark:text-foreground-dark"
                >
                    Bill saved.
                </Text>
            ) : null}
            <Pressable
                testID="admin-bill-fields-save"
                variant="default"
                size="lg"
                accessibilityState={{ busy: loading }}
                disabled={loading}
                accessibilityLabel="Save the bill"
                onPress={() => void save()}
            >
                <Text className="text-base font-open-sans-semibold text-accent-foreground-light dark:text-accent-foreground-dark">
                    {loading ? "Saving..." : "Save Bill"}
                </Text>
            </Pressable>
        </View>
    );
}
