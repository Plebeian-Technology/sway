export interface MdNode {
    type: string;
    value?: string;
    alt?: string | null;
    label?: string | null;
    identifier?: string;
    children?: MdNode[];
    [key: string]: unknown;
}

interface Budget {
    left: number;
    cut: boolean;
}

const ATOMIC_TYPES = new Set([
    "link",
    "linkReference",
    "inlineCode",
    "code",
    "table",
    "image",
    "imageReference",
    "footnoteReference",
]);

const LINK_LIKE_TYPES = new Set(["link", "linkReference", "image", "imageReference"]);

const visibleText = (node: MdNode): string => {
    if (node.children) return node.children.map(visibleText).join("");
    if (node.type === "image" || node.type === "imageReference") return node.alt ?? "";
    if (node.type === "footnoteReference") return `[${node.label ?? node.identifier ?? ""}]`;
    if (node.type === "break") return "\n";
    return node.value ?? "";
};

const trim = (node: MdNode, budget: Budget): MdNode | null => {
    if (node.type === "definition") return null;

    const text = visibleText(node);

    if (ATOMIC_TYPES.has(node.type) || !node.children) {
        if (LINK_LIKE_TYPES.has(node.type) && !text) return null;
        if (budget.left <= 0) {
            if (node.type !== "break") budget.cut = true;
            return null;
        }
        if (!text && !ATOMIC_TYPES.has(node.type)) return node;
        if (ATOMIC_TYPES.has(node.type) || text.length <= budget.left) {
            budget.left -= text.length;
            return node;
        }
        const kept = text.slice(0, budget.left);
        budget.left = 0;
        budget.cut = true;
        const lastSpace = kept.lastIndexOf(" ");
        return { ...node, value: lastSpace > 0 ? kept.slice(0, lastSpace) : kept };
    }

    const children: MdNode[] = [];
    for (const child of node.children) {
        if (budget.cut) break;
        const kept = trim(child, budget);
        if (kept) children.push(kept);
    }
    if (children.length === 0) return null;
    return { ...node, children };
};

const appendEllipsis = (node: MdNode): boolean => {
    if (node.children) {
        for (let i = node.children.length - 1; i >= 0; i--) {
            if (appendEllipsis(node.children[i])) return true;
        }
        if (node.type === "paragraph" || node.type === "heading" || node.type === "tableCell") {
            node.children.push({ type: "text", value: "…" });
            return true;
        }
        return false;
    }
    if (node.type === "text" && node.value !== undefined) {
        node.value = `${node.value.replace(/[\s,;:.—–-]+$/, "")}…`;
        return true;
    }
    return false;
};

// @lat: [[bill-summary-display#A snippet is cut on the parsed tree]]
export const truncateMarkdownTree = (root: MdNode, maxChars: number): { tree: MdNode; isTruncated: boolean } => {
    const budget: Budget = { left: maxChars, cut: false };
    const tree = trim(root, budget) ?? { ...root, children: [] };
    if (budget.cut) appendEllipsis(tree);
    return { tree, isTruncated: budget.cut };
};

// @lat: [[bill-summary-display#A snippet keeps inline formatting in one paragraph]]
export const snippetTree = (root: MdNode): MdNode => {
    const phrasing: MdNode[] = [];
    const visit = (node: MdNode) => {
        if (node.type === "paragraph") {
            const children = node.children ?? [];
            if (children.length === 0) return;
            if (phrasing.length > 0) phrasing.push({ type: "text", value: " " });
            phrasing.push(...children);
        } else if (node.type === "list" || node.type === "listItem" || node.type === "blockquote") {
            node.children?.forEach(visit);
        }
    };
    root.children?.forEach(visit);
    return { ...root, children: phrasing.length > 0 ? [{ type: "paragraph", children: phrasing }] : [] };
};

const remarkSnippet = (options: { maxChars: number }) => (root: MdNode) => {
    const { tree } = truncateMarkdownTree(snippetTree(root), options.maxChars);
    root.children = tree.children ?? [];
};

export default remarkSnippet;
