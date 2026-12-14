import { TOrganizationOption } from "app/frontend/components/admin/creator/types";
import { Support } from "app/frontend/sway_constants";
import { Plus } from "lucide-react";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Input } from "app/frontend/components/ui/input";
import BillCreatorOrgSelectedChips from "app/frontend/components/admin/creator/organizations/BillCreatorOrgSelectedChips";

interface IProps {
    selected: TOrganizationOption[];
    availableOptions: TOrganizationOption[];
    onAppend: (option: TOrganizationOption) => void;
    onRemove: (value: number | string) => void;
}

const BillCreatorOrgCombobox: React.FC<IProps> = ({ selected, availableOptions, onAppend, onRemove }) => {
    const [query, setQuery] = useState<string>("");
    const [open, setOpen] = useState<boolean>(false);
    const containerRef = useRef<HTMLDivElement | null>(null);

    // @lat: [[bill-creator-organizations-panel#Why sessionCacheRef is written at the remove event, not via an effect]]
    const nextTempId = useRef<number>(-1);

    const selectedIds = useMemo(() => new Set(selected.map((o) => o.value)), [selected]);

    useEffect(() => {
        if (!open) return;
        const onDocClick = (e: MouseEvent) => {
            if (!containerRef.current) return;
            if (!containerRef.current.contains(e.target as Node)) {
                setOpen(false);
            }
        };
        document.addEventListener("mousedown", onDocClick);
        return () => document.removeEventListener("mousedown", onDocClick);
    }, [open]);

    const normalizedQuery = useMemo(() => query.replace(/\s+/g, " ").trim(), [query]);

    const filtered = useMemo(() => {
        const q = normalizedQuery.toLowerCase();
        const unselected = availableOptions.filter((o) => !selectedIds.has(o.value));
        if (!q) return unselected;
        return unselected.filter((o) => o.label.toLowerCase().includes(q));
    }, [availableOptions, selectedIds, normalizedQuery]);

    const matchingScopes = new Set(
        [...availableOptions, ...selected]
            .filter(
                (option) => option.label.replace(/\s+/g, " ").trim().toLowerCase() === normalizedQuery.toLowerCase(),
            )
            .map((option) => option.scope),
    );
    const canCreate = normalizedQuery.length > 0 && matchingScopes.size === 0;
    const separateScope =
        matchingScopes.size === 1
            ? matchingScopes.has("global")
                ? "local"
                : matchingScopes.has("local")
                  ? "global"
                  : undefined
            : undefined;

    const appendOrganization = useCallback(
        (option: TOrganizationOption) => {
            onAppend(option);
            setQuery("");
            setOpen(false);
        },
        [onAppend],
    );

    const handleCreate = useCallback(() => {
        if (!normalizedQuery) return;
        appendOrganization({
            value: nextTempId.current--,
            label: normalizedQuery,
            scope: separateScope ?? "local",
            summary: "",
            support: Support.For,
            icon_url: undefined,
        });
    }, [appendOrganization, normalizedQuery, separateScope]);

    const onKeyDown = useCallback(
        (e: React.KeyboardEvent<HTMLInputElement>) => {
            if (e.key === "Enter") {
                e.preventDefault();
                if (filtered.length > 1) return;
                if (filtered.length === 1) {
                    appendOrganization(filtered[0]);
                    return;
                }
                if (canCreate) {
                    handleCreate();
                }
            } else if (e.key === "Escape") {
                setOpen(false);
            }
        },
        [appendOrganization, canCreate, filtered, handleCreate],
    );

    return (
        <div ref={containerRef} className="relative flex flex-col gap-2">
            <BillCreatorOrgSelectedChips selected={selected} onRemove={onRemove} />

            <Input
                type="text"
                value={query}
                placeholder="Search or create an organization..."
                onChange={(e) => {
                    setQuery(e.target.value);
                    setOpen(true);
                }}
                onFocus={() => setOpen(true)}
                onKeyDown={onKeyDown}
            />

            {open && (filtered.length > 0 || canCreate || separateScope) && (
                <div className="absolute top-full left-0 right-0 z-30 mt-1 max-h-64 overflow-auto rounded-xl border-neo border-border-strong bg-popover shadow-neo">
                    {filtered.map((option) => (
                        <button
                            key={`org-option-${option.value}`}
                            type="button"
                            aria-label={`${option.label} ${option.scope === "global" ? "Global" : "Local"}`}
                            onClick={() => appendOrganization(option)}
                            className="flex min-h-11 w-full items-center justify-between gap-2 px-3 py-2.5 text-left text-sm hover:bg-accent/15 focus-visible:bg-accent/20 outline-none sm:min-h-9"
                        >
                            <span>{option.label}</span>
                            <span>{option.scope === "global" ? "Global" : "Local"}</span>
                        </button>
                    ))}
                    {(canCreate || separateScope) && (
                        <button
                            type="button"
                            onClick={handleCreate}
                            className="flex min-h-11 w-full items-center gap-2 border-t-neo border-border-soft px-3 py-2.5 text-left text-sm font-semibold hover:bg-accent/15 focus-visible:bg-accent/20 outline-none sm:min-h-9"
                        >
                            <Plus aria-hidden className="size-4" />
                            <span>
                                {separateScope
                                    ? `Create separate ${separateScope} organization`
                                    : `Create “${normalizedQuery}”`}
                            </span>
                        </button>
                    )}
                </div>
            )}
        </div>
    );
};

export default BillCreatorOrgCombobox;
