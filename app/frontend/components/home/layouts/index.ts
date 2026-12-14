import type { ThemeId } from "app/frontend/styles/themes";

import BannerHomeLayout from "app/frontend/components/home/layouts/BannerHomeLayout";
import CornerstoreHomeLayout from "app/frontend/components/home/layouts/CornerstoreHomeLayout";
import DefaultHomeLayout from "app/frontend/components/home/layouts/DefaultHomeLayout";
import MonochromeHomeLayout from "app/frontend/components/home/layouts/MonochromeHomeLayout";
import ProtocolHomeLayout from "app/frontend/components/home/layouts/ProtocolHomeLayout";
import type { HomeLayout } from "app/frontend/components/home/layouts/types";

// @lat: [[home-layout-theme-concepts#Themed home layout design concepts]]
const HOME_LAYOUTS: Partial<Record<ThemeId, HomeLayout>> = {
    banner: BannerHomeLayout,
    cornerstore: CornerstoreHomeLayout,
    monochrome: MonochromeHomeLayout,
    protocol: ProtocolHomeLayout,
};

export function homeLayoutFor(themeId: ThemeId): HomeLayout {
    return HOME_LAYOUTS[themeId] ?? DefaultHomeLayout;
}

export type { HomeLayout } from "app/frontend/components/home/layouts/types";
