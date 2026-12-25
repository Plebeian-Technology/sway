import { cn } from "@/lib/utils";

import { NEO_SELECT_CLASS, type LocaleSelectOption } from "app/frontend/components/ui/LocaleSelect";
import { useActiveThemeId } from "app/frontend/hooks/useActiveThemeId";
import type { ThemeId } from "app/frontend/styles/themes";

interface IProps {
    id: string;
    options: Array<LocaleSelectOption & { disabled?: boolean }>;
    value: number | string | undefined;
    onChange: (id: number) => void;
    disabled?: boolean;
    className?: string;
}

// @lat: [[theme-tokens#Theme tokens#Why native select chrome is defined once, globally]]
const THEME_SELECT_CLASSES: Partial<Record<ThemeId, string>> = {
    banner: "bnl-select",
    cornerstore: "csl-select",
    monochrome: "monochrome-select",
};

const SwayLocalePicker: React.FC<IProps> = ({ id, options, value, onChange, disabled, className }) => {
    const themeId = useActiveThemeId();

    return (
        <select
            id={id}
            value={value}
            disabled={disabled}
            onChange={(event) => onChange(Number(event.target.value))}
            className={cn(THEME_SELECT_CLASSES[themeId] ?? NEO_SELECT_CLASS, className)}
        >
            {options.map((option) => (
                <option key={option.value} value={option.value} disabled={option.disabled}>
                    {option.label}
                </option>
            ))}
        </select>
    );
};

export default SwayLocalePicker;
