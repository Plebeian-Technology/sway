import { fireEvent, render, screen } from "@testing-library/react";
import { expect, it, vi } from "vitest";
import NewUserOrganizationPosition from "app/frontend/pages/organizations/NewUserOrganizationPosition";

const get = vi.hoisted(() => vi.fn<() => void>());

vi.mock("@inertiajs/react", () => ({
    router: { get },
    useForm: (data: unknown) => ({ data, errors: {} }),
    usePage: () => ({
        props: {
            membership: { id: 4, organization: { id: 9, sway_locale_id: null } },
            position_locales: [
                { id: 1, name: "baltimore-maryland-united_states" },
                { id: 2, name: "maryland-maryland-united_states" },
            ],
            position_locale_id: 1,
        },
    }),
}));
vi.mock("app/frontend/pages/organizations/UserOrganizationMembership", () => ({ default: () => null }));

it("requests the chosen jurisdiction on the global organization's new position page", () => {
    render(<NewUserOrganizationPosition />);
    fireEvent.change(screen.getByLabelText("Jurisdiction"), { target: { value: "2" } });
    expect(get).toHaveBeenCalledWith(
        "/organizations/9/positions/new",
        { position_locale_id: "2" },
        expect.objectContaining({ preserveScroll: true }),
    );
});
