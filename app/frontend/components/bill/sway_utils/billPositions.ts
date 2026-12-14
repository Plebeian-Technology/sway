import type { sway } from "sway";

import { labelPositionOrganizations } from "app/frontend/sway_utils/organizationPositionLabels";
import { Support } from "app/frontend/sway_constants";
import { PARITY_COPY } from "app/frontend/sway_constants/parityCopy";

export interface BillOrgPosition {
    org: sway.IOrganizationBase;
    position: sway.IOrganizationPosition;
}

export interface BillPositions {
    all: BillOrgPosition[];
    supporting: BillOrgPosition[];
    opposing: BillOrgPosition[];
}

// @lat: [[bills-controller-design#BillsController design#The bill page returns active organization positions as flat rows]]
export const selectBillPositions = (
    positions: sway.IBillOrganizationPosition[] | undefined,
    billId: number,
): BillPositions => {
    const visible = (positions ?? []).filter((position) => position.bill_id === billId && position.summary);
    const all = labelPositionOrganizations(visible).map((position) => ({ org: position.organization, position }));
    return {
        all,
        supporting: all.filter(({ position }) => position.support === Support.For),
        opposing: all.filter(({ position }) => position.support === Support.Against),
    };
};

export interface VoteTally {
    forPercent: number;
    againstPercent: number;
}

// @lat: [[voter-privacy-threshold#The web bill page asks one helper whether to draw a comparison]]
export const isVoteComparisonSuppressed = (
    billScore: Pick<sway.IBaseScore, "comparison_suppressed"> | null | undefined,
): boolean => billScore?.comparison_suppressed !== false;

// @lat: [[voter-privacy-threshold#Bill lists print one line for a hidden tally]]
export const suppressedVoteComparisonLine = (): string => PARITY_COPY.bill.voteComparisonPlaceholder.notEnoughVotes;

export interface DistrictVoteSplit {
    district: sway.IDistrict;
    forPercent: number;
    againstPercent: number;
}

// @lat: [[voter-privacy-threshold#Districts are sent as percentages only]]
export const selectDistrictVoteSplits = (billScore: sway.IBillScore | null | undefined): DistrictVoteSplit[] => {
    if (!billScore || isVoteComparisonSuppressed(billScore)) return [];

    return (billScore.districts ?? [])
        .flatMap((row) =>
            row.comparison_suppressed || row.at_large || row.for_percent === null || row.against_percent === null
                ? []
                : [{ district: row.district, forPercent: row.for_percent, againstPercent: row.against_percent }],
        )
        .sort((a, b) => a.district.number - b.district.number);
};

export const selectVoteTally = (
    billScore: Pick<sway.IBaseScore, "for_percent" | "against_percent"> | null | undefined,
): VoteTally => ({
    forPercent: billScore?.for_percent ?? 0,
    againstPercent: billScore?.against_percent ?? 0,
});

export type VoteMajorityStatus = "No votes yet" | "Evenly split" | "For leading" | "Against leading";

// @lat: [[vote-majority-vocabulary#Vote majority vocabulary#Replacement architecture#VoteMajorityResult interface]]
export interface VoteMajorityResult {
    userVoted: boolean;
    userSupports: boolean;
    majorityStatus: VoteMajorityStatus;
    withMajority: boolean | null;
}

// @lat: [[vote-majority-vocabulary#Vote majority vocabulary#Replacement architecture#selectVoteMajority helper]]
export const selectVoteMajority = (
    userVote: sway.IUserVote | null | undefined,
    tally: VoteTally,
): VoteMajorityResult => {
    const { forPercent, againstPercent } = tally;
    const userVoted = Boolean(userVote);
    const userSupports = userVote?.support === Support.For;
    const majorityStatus: VoteMajorityStatus =
        forPercent + againstPercent === 0
            ? "No votes yet"
            : forPercent === againstPercent
              ? "Evenly split"
              : forPercent > againstPercent
                ? "For leading"
                : "Against leading";
    const withMajority =
        userVoted && forPercent + againstPercent > 0 && forPercent !== againstPercent
            ? userSupports === forPercent > againstPercent
            : null;
    return { userVoted, userSupports, majorityStatus, withMajority };
};
