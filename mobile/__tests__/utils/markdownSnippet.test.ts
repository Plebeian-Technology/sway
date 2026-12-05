import { parseMarkdown, snippetTree, truncateMarkdown, visibleText } from "../../src/utils/markdownTree";

describe("snippetTree", () => {
    it("drops headings and joins paragraphs and list items into one paragraph that keeps inline formatting", () => {
        const tree = snippetTree(
            parseMarkdown(
                "### Purpose\nCreates the **Overlay District**.\n\n### Key Provisions\n- Exempts parking.\n- Bans curb cuts.",
            ),
        );

        expect(tree.children).toHaveLength(1);
        const [paragraph] = tree.children;
        expect(paragraph.type).toBe("paragraph");
        expect(visibleText(paragraph)).toBe("Creates the Overlay District. Exempts parking. Bans curb cuts.");
        expect(JSON.stringify(paragraph)).toContain('"type":"strong"');
    });

    it("does not change the cached parse tree", () => {
        const content = "### Purpose\nCreates the district.";
        snippetTree(parseMarkdown(content));
        expect(parseMarkdown(content).children[0].type).toBe("heading");
    });

    it("cuts a snippet on the flattened tree", () => {
        const { tree, isTruncated } = truncateMarkdown(
            snippetTree(parseMarkdown("### Purpose\nCreates the district.")),
            7,
        );
        expect(isTruncated).toBe(true);
        expect(visibleText(tree)).toBe("Creates");
    });
});
