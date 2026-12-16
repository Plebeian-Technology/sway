import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it } from "vitest";
import { Label } from "../label";

describe("Label", () => {
    it("allows double-click selection and still activates the associated control", () => {
        render(
            <>
                <Label htmlFor="notifications">Notifications</Label>
                <input type="checkbox" id="notifications" />
            </>,
        );

        const label = screen.getByText("Notifications");
        expect(fireEvent.mouseDown(label, { detail: 2 })).toBe(true);

        fireEvent.click(label);
        expect(screen.getByRole("checkbox", { name: "Notifications" })).toBeChecked();
    });
});
