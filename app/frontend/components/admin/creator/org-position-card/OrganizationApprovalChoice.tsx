import { Button } from "app/frontend/components/ui/button";
import type { sway } from "sway";

export type IOrganizationApprovalCandidate = Pick<sway.IOrganization, "id" | "name" | "sway_locale_id">;

interface IProps {
    candidateIds: number[];
    organizations: IOrganizationApprovalCandidate[];
    disabled: boolean;
    onChoose: (id: number) => void;
}

// @lat: [[organization-position-removal#Renaming an organization changes it everywhere in its locale]]
const OrganizationApprovalChoice: React.FC<IProps> = ({ candidateIds, organizations, disabled, onChoose }) => {
    if (candidateIds.length === 0) return null;
    const candidates = organizations.filter(({ id }) => candidateIds.includes(id));

    return (
        <fieldset className="flex flex-wrap gap-2" disabled={disabled}>
            <legend className="mb-2 text-sm font-medium">Choose the organization for this position.</legend>
            {candidates.map(({ id, name, sway_locale_id }) => (
                <Button key={id} type="button" size="sm" variant="outline" onClick={() => onChoose(id)}>
                    Approve for {name} ({sway_locale_id === null ? "Global" : "Local"})
                </Button>
            ))}
        </fieldset>
    );
};

export default OrganizationApprovalChoice;
