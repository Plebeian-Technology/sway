import { describe, expect, it } from "vitest";

import type { ThemeId } from "app/frontend/styles/themes";

import BannerHomeLayout from "app/frontend/components/home/layouts/BannerHomeLayout";
import CornerstoreHomeLayout from "app/frontend/components/home/layouts/CornerstoreHomeLayout";
import DefaultHomeLayout from "app/frontend/components/home/layouts/DefaultHomeLayout";
import MonochromeHomeLayout from "app/frontend/components/home/layouts/MonochromeHomeLayout";
import ProtocolHomeLayout from "app/frontend/components/home/layouts/ProtocolHomeLayout";
import { homeLayoutFor } from "app/frontend/components/home/layouts/index";

// @lat: [[home-layout-theme-concepts#Themed home layout design concepts]]
describe("homeLayoutFor", () => {
    it("returns the per-theme home layout for themes that register one", () => {
        expect(homeLayoutFor("banner")).toBe(BannerHomeLayout);
        expect(homeLayoutFor("cornerstore")).toBe(CornerstoreHomeLayout);
        expect(homeLayoutFor("monochrome")).toBe(MonochromeHomeLayout);
        expect(homeLayoutFor("protocol")).toBe(ProtocolHomeLayout);
    });

    it("falls back to DefaultHomeLayout for themes without a registered layout", () => {
        const fallbackThemes: ThemeId[] = ["sway"];

        for (const themeId of fallbackThemes) {
            expect(homeLayoutFor(themeId)).toBe(DefaultHomeLayout);
        }
    });

    it("does not fall back to DefaultHomeLayout for dedicated readability theme layouts", () => {
        expect(homeLayoutFor("monochrome")).not.toBe(DefaultHomeLayout);
    });
});
