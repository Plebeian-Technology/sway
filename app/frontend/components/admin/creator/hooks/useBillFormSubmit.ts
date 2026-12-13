import type { InertiaFormProps } from "@inertiajs/react";
import { IApiBillCreator } from "app/frontend/components/admin/creator/types";
import { buildBillCreatorBody } from "app/frontend/components/admin/creator/utils/buildBillCreatorBody";
import { notify } from "app/frontend/sway_utils";
import { pageExpired } from "app/frontend/sway_utils/pageExpired";
import { useCallback } from "react";
import type { sway } from "sway";

const REQUIRED_FIELDS: ReadonlyArray<[keyof IApiBillCreator, string]> = [
    ["status", "Please select the bill status before saving."],
    ["chamber", "Please select the bill chamber before saving."],
    ["legislator_id", "Please select the bill sponsor before saving."],
];

interface IUseBillFormSubmit {
    form: InertiaFormProps<IApiBillCreator>;
    bill?: Pick<sway.IApiBill, "id" | "legislator_id">;
    // @lat: [[bill-interesting-score#The bill interesting score#Why locale selection stays in the shell]]
    swayLocaleId?: number;
    onSaved: () => void;
}

export const useBillFormSubmit = ({
    form,
    bill,
    swayLocaleId,
    onSaved,
}: IUseBillFormSubmit): {
    onSubmit: React.SubmitEventHandler<HTMLFormElement>;
    sponsorOptional: boolean;
} => {
    const { setData, transform, post, put } = form;
    const billId = bill?.id;
    const sponsorOptional = Boolean(billId && !bill?.legislator_id);

    const onSubmit = useCallback<React.SubmitEventHandler<HTMLFormElement>>(
        (e) => {
            e.preventDefault();

            if (!swayLocaleId) {
                notify({ level: "error", title: "Please select a locale before saving." });
                return;
            }

            const formData = new FormData(e.currentTarget);
            const rawData = Object.fromEntries(formData.entries()) as unknown as IApiBillCreator;
            const body = buildBillCreatorBody(rawData, form.data.summary ?? "", swayLocaleId);

            for (const [field, message] of REQUIRED_FIELDS) {
                if (field === "legislator_id" && sponsorOptional) continue;
                if (!body[field]) {
                    notify({ level: "error", title: message });
                    return;
                }
            }

            const { legislator_id, ...withoutSponsor } = body;
            const changes = legislator_id ? body : withoutSponsor;
            Object.entries(changes).forEach(([key, value]) => {
                setData(key as keyof IApiBillCreator, value as never);
            });

            // @lat: [[legislation-ingestion#Declared fallback associations]]
            transform(({ legislator_id: _, ...current }) => ({ ...current, ...changes }));

            const requestOptions: NonNullable<Parameters<typeof post>[1]> = {
                preserveScroll: true,
                // @lat: [[identity-and-access#Identity and access#Sessions, cookies and bearer tokens#A refused CSRF write leaves a fresh retry path]]
                onSuccess: (page) => {
                    if (pageExpired(page)) {
                        notify({
                            level: "error",
                            title: "The page expired, so nothing was saved. Try again.",
                        });
                        return;
                    }
                    onSaved();
                },
            };

            // @lat: [[bill-creator-shell#The Bill Creator shell#Why a bill save carries its own return tab]]
            if (billId) {
                put(`/bills/${billId}`, requestOptions);
            } else {
                post("/bills", requestOptions);
            }
        },
        [form.data.summary, setData, transform, post, put, swayLocaleId, billId, sponsorOptional, onSaved],
    );

    return { onSubmit, sponsorOptional };
};
