/**
 // @lat: [[mobile-navigation-test-guards#Why AuthStack, AppDrawer labels, and header-title-audit read source as plain text#AuthStack.routes.spec.ts: guard rail for the sign-in navigation stack]]
 */

import * as fs from "fs";
import * as path from "path";

const AUTH_STACK_SRC = fs.readFileSync(path.join(__dirname, "..", "src", "navigation", "AuthStack.tsx"), "utf8");

const TYPES_SRC = fs.readFileSync(path.join(__dirname, "..", "src", "navigation", "types.ts"), "utf8");

describe("AuthStack route regression guard", () => {
    it("AuthStackParamList declares Auth, DeviceUnsupported and PreviewSway", () => {
        expect(TYPES_SRC).toContain("Auth: undefined;");
        expect(TYPES_SRC).toContain("DeviceUnsupported: undefined;");
        expect(TYPES_SRC).toContain("PreviewSway: undefined;");

        expect(TYPES_SRC).not.toMatch(/SignIn\s*:/);
        expect(TYPES_SRC).not.toMatch(/PhoneEntry\s*:/);
        expect(TYPES_SRC).not.toMatch(/PasskeyAuth\s*:/);
        expect(TYPES_SRC).not.toMatch(/SmsFallback\s*:/);
        expect(TYPES_SRC).not.toMatch(/SwayRegistration\s*:/);
    });

    it("AuthStack source file does not reference deleted screen module imports", () => {
        expect(AUTH_STACK_SRC).not.toContain("SignInScreen");
        expect(AUTH_STACK_SRC).not.toContain("PhoneEntryScreen");
        expect(AUTH_STACK_SRC).not.toContain("PasskeyAuthScreen");
        expect(AUTH_STACK_SRC).not.toContain("SmsFallbackScreen");
        expect(AUTH_STACK_SRC).not.toContain("SwayRegistrationScreen");
    });

    it("mounts all three signed-out routes", () => {
        const names = Array.from(AUTH_STACK_SRC.matchAll(/Stack\.Screen\s+name="([^"]+)"/g), ([, name]) => name);
        expect(names).toEqual(["Auth", "DeviceUnsupported", "PreviewSway"]);
    });
});
