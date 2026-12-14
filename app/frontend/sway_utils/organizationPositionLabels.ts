// @lat: [[organization-affiliation-labels#Organization affiliation labels#Every position carries its own tag]]
import { PARITY_COPY } from "../sway_constants/parityCopy";

interface PositionWithOrganization {
    organization?: { name: string; sway_locale_id?: number | null };
}

// @lat: [[organization-position-removal#Bill reader positions include their organization]]
export const labelPositionOrganizations = <T extends PositionWithOrganization>(positions: T[]): T[] => {
    const names = new Set<string>();
    const duplicates = new Set<string>();
    for (const { organization } of positions) {
        if (!organization) continue;
        const key = organization.name.toLowerCase();
        if (names.has(key)) duplicates.add(key);
        names.add(key);
    }
    return positions.map((position) => {
        const { organization } = position;
        if (organization?.sway_locale_id === undefined || !duplicates.has(organization.name.toLowerCase()))
            return position;
        const scope = organization.sway_locale_id === null ? "Global" : "Local";
        return { ...position, organization: { ...organization, name: `${organization.name} (${scope})` } };
    });
};

export type OrganizationPositionSourceKind =
    | "hearing_testimony"
    | "news_article"
    | "sway_admin"
    | "organization"
    | null;

export const organizationPositionTag = (
    organizationName: string,
    sourceKind: OrganizationPositionSourceKind | undefined,
): string =>
    sourceKind === "organization" ? PARITY_COPY.orgs.postedBy(organizationName) : PARITY_COPY.orgs.compiledBySway;

// @lat: [[organization-affiliation-labels#Organization affiliation labels#A compiled position names its source]]
export const organizationPositionSourceLabel = (
    sourceKind: OrganizationPositionSourceKind | undefined,
): string | undefined => {
    if (sourceKind === "hearing_testimony") return PARITY_COPY.orgs.sourceHearingTestimony;
    if (sourceKind === "news_article") return PARITY_COPY.orgs.sourceNewsArticle;
    return undefined;
};
