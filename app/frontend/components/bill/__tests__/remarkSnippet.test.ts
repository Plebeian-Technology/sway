import { describe, expect, it } from "vitest";

import { type MdNode, snippetTree, truncateMarkdownTree } from "app/frontend/components/bill/remarkSnippet";

const text = (value: string): MdNode => ({ type: "text", value });
const paragraph = (...children: MdNode[]): MdNode => ({ type: "paragraph", children });
const root = (...children: MdNode[]): MdNode => ({ type: "root", children });

// @lat: [[bill-summary-display#A snippet is cut on the parsed tree]]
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

// @lat: [[bill-summary-display#A snippet keeps inline formatting in one paragraph]]
describe("snippetTree", () => {
    it("drops headings and joins paragraphs, list items and quotes into one paragraph with their inline formatting", () => {
        const strong: MdNode = { type: "strong", children: [text("Overlay District")] };
        const tree = root(
            { type: "heading", depth: 3, children: [text("Purpose")] },
            paragraph(text("Creates the "), strong, text(".")),
            { type: "heading", depth: 3, children: [text("Key Provisions")] },
            {
                type: "list",
                children: [
                    { type: "listItem", children: [paragraph(text("Exempts parking."))] },
                    { type: "listItem", children: [paragraph(text("Bans curb cuts."))] },
                ],
            },
            { type: "blockquote", children: [paragraph(text("Quoted."))] },
            { type: "code", value: "dropped" },
        );

        expect(snippetTree(tree)).toEqual(
            root(
                paragraph(
                    text("Creates the "),
                    strong,
                    text("."),
                    text(" "),
                    text("Exempts parking."),
                    text(" "),
                    text("Bans curb cuts."),
                    text(" "),
                    text("Quoted."),
                ),
            ),
        );
    });

    it("returns an empty root when the summary holds only headings", () => {
        expect(snippetTree(root({ type: "heading", depth: 3, children: [text("Purpose")] }))).toEqual(root());
    });
});
