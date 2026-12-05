import { describe, expect, it } from "vitest";

import { type MdNode, truncateMarkdownTree } from "app/frontend/components/bill/remarkTruncate";

const text = (value: string): MdNode => ({ type: "text", value });
const paragraph = (...children: MdNode[]): MdNode => ({ type: "paragraph", children });
const root = (...children: MdNode[]): MdNode => ({ type: "root", children });

// @lat: [[bill-summary-display#A shortened summary is cut on the parsed tree]]
describe("truncateMarkdownTree", () => {
    it("keeps a tree that fits the budget untouched", () => {
        const tree = root(paragraph(text("Short summary.")));
        expect(truncateMarkdownTree(tree, 100)).toEqual({ tree, isTruncated: false });
    });

    it("drops blocks past the budget and ends the last kept text with an ellipsis at a word boundary", () => {
        const { tree, isTruncated } = truncateMarkdownTree(
            root(
                { type: "heading", depth: 3, children: [text("Purpose")] },
                paragraph(text("Creates the Harford Road Overlay District.")),
                paragraph(text("Never reached.")),
            ),
            25,
        );

        expect(isTruncated).toBe(true);
        expect(tree).toEqual(
            root({ type: "heading", depth: 3, children: [text("Purpose")] }, paragraph(text("Creates the…"))),
        );
    });

    it("keeps a link whole when it starts inside the budget", () => {
        const link: MdNode = { type: "link", url: "https://example.com", children: [text("a long link label here")] };
        const { tree } = truncateMarkdownTree(root(paragraph(text("See "), link, text(" and more text after"))), 6);

        expect(tree).toEqual(root(paragraph(text("See "), { ...link, children: [text("a long link label here…")] })));
    });
});
