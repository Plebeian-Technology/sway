// @lat: [[legislator-directory-layouts#Legislator directory layout selection]]

import type { ThemeId } from "app/frontend/styles/themes";
import React, { lazy } from "react";

import DefaultLegislatorsLayout from "app/frontend/components/legislators/layouts/DefaultLegislatorsLayout";
import type { ILegislatorsLayoutProps } from "app/frontend/components/legislators/layouts/types";

const MonochromeLegislatorsLayout = lazy(
    () => import("app/frontend/components/legislators/layouts/MonochromeLegislatorsLayout"),
);

const LEGISLATOR_LIST_LAYOUTS: Partial<Record<ThemeId, React.ComponentType<ILegislatorsLayoutProps>>> = {
    monochrome: MonochromeLegislatorsLayout,
};

export function legislatorsLayoutFor(themeId: ThemeId): React.ComponentType<ILegislatorsLayoutProps> {
    return LEGISLATOR_LIST_LAYOUTS[themeId] ?? DefaultLegislatorsLayout;
}

export { DefaultLegislatorsLayout };
export type { ILegislatorsLayoutProps };
