const clickable = "a[href], button, label, [role='button'], [role='link'], [role='tab'], [role='switch']";

const selectionEndpoints = (selection: Selection | null) => [
    selection?.anchorNode,
    selection?.anchorOffset,
    selection?.focusNode,
    selection?.focusOffset,
];

// @lat: [[system-shape#One process, two languages#Selectable interface text]]
export function registerTextSelectionGuard() {
    let start: { x: number; y: number; selection: ReturnType<typeof selectionEndpoints> } | undefined;

    document.addEventListener(
        "pointerdown",
        (event) => {
            start =
                event.pointerType === "mouse" && event.button === 0
                    ? { x: event.clientX, y: event.clientY, selection: selectionEndpoints(document.getSelection()) }
                    : undefined;
        },
        true,
    );

    document.addEventListener(
        "click",
        (event) => {
            const gesture = start;
            start = undefined;
            if (!gesture || event.detail === 0 || (event.clientX === gesture.x && event.clientY === gesture.y)) return;

            const control = event.target instanceof Element ? event.target.closest(clickable) : null;
            const selection = document.getSelection();
            if (!control || !selection || selection.isCollapsed || !selection.containsNode(control, true)) return;
            if (selectionEndpoints(selection).every((point, index) => point === gesture.selection[index])) return;

            event.preventDefault();
            event.stopPropagation();
        },
        true,
    );
}
