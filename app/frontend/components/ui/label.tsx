import * as React from "react";

import { cn } from "@/lib/utils";

// @lat: [[system-shape#One process, two languages#Selectable interface text]]
function Label({ className, htmlFor, ...props }: React.ComponentProps<"label">) {
    return (
        <label
            data-slot="label"
            htmlFor={htmlFor}
            className={cn(
                "flex items-center gap-2 text-sm leading-none font-medium select-text group-data-[disabled=true]:opacity-50 peer-disabled:cursor-not-allowed peer-disabled:opacity-50",
                className,
            )}
            {...props}
        />
    );
}

export { Label };
