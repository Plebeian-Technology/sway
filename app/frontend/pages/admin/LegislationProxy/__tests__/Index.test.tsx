import { cleanup, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";
import Index from "../Index";

vi.mock("@inertiajs/react", () => ({
    Link: ({ children, href }: { children: React.ReactNode; href: string }) => <a href={href}>{children}</a>,
    usePoll: vi.fn<() => void>(),
}));

const snapshot = {
    exit_id: "exit1",
    ipv4: "1.1.1.1",
    verified_at_4: 1720000000,
    ipv6: null,
    verified_at_6: null,
    established: 42,
    rejected: 0,
    started_at: 1710000000,
    last_established_at: 1720000000,
    last_rejected_at: null,
};

describe("Legislation proxy", () => {
    afterEach(cleanup);
    it("shows the exit, dated observations and zero rejections", () => {
        render(<Index proxy={{ ...snapshot, state: "online" }} />);
        expect(screen.getByRole("link", { name: "Admin" }).getAttribute("href")).toBe("/admin");
        for (const value of ["exit1", "1.1.1.1", "42", "0"]) expect(screen.getByText(value)).toBeTruthy();
        expect(document.querySelector("time[datetime='2024-07-03T09:46:40.000Z']")).toBeTruthy();
    });
    it.each(["disabled", "unavailable", "blocked"] as const)("explains %s without showing an old exit", (state) => {
        render(<Index proxy={{ ...snapshot, state }} />);
        expect(screen.getByText(new RegExp(`^(Proxy|Status|Exit) ${state}$`, "i"))).toBeTruthy();
        expect(screen.queryByText("1.1.1.1")).toBeNull();
    });
});
