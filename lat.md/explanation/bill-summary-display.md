---
lat:
  mode: explanation
---

# How a bill summary is shown

A bill summary is Markdown, and every surface that shows one renders that Markdown rather than flattening it into a paragraph.

## Every surface renders the Markdown

Summaries arrive structured: [[llm-summaries#LLM bill summaries#Public summary content and source grounding]] asks for sections such as Purpose and Key Provisions, with lists under them. Flattening that text joins each heading onto the sentence after it and runs the list items together, which reads as one wall of text.

On the web, every surface goes through [[app/frontend/components/bill/layouts/LazyBillSummaryMarkdown.tsx]]: the bill detail layouts, the six bill-list layouts, the default bill card, the Banner layout's dek, the home feed and the partner embed. On mobile, [[mobile/src/components/Markdown.tsx#Markdown]] does the same job for the bill card, the bill screen and the feed. The legacy `NEWLINE` and `ENDING` markers some stored summaries still carry are normalized inside the renderer, so no caller strips them first.

The embed keeps its `brief_summary` key, because pages outside Sway load the widget, but [[app/serializers/embed_bill_resource.rb#EmbedBillResource]] now sends the summary unflattened. The server used to take the first paragraph, and with structured summaries that paragraph is a heading.

## A shortened summary is cut on the parsed tree

A list card or a dek has room for a sentence or two, so it passes a character budget and the renderer shortens the parsed tree instead of the source text.

Cutting the source string would split a link, a list item or an emphasis marker and leave raw syntax on screen. [[app/frontend/components/bill/remarkTruncate.ts#truncateMarkdownTree]] counts only the text a reader sees, keeps a link or code span whole once it starts inside the budget, ends a cut text at a word boundary, and marks the cut with an ellipsis. It follows the same rules as mobile's [[mobile/src/utils/markdownTree.ts#truncateMarkdown]] ([[mobile-markdown-rendering#Parsing and truncation]]), so a summary cut to the same budget looks the same on both. The web copy works on a minimal node shape because the web package does not depend on the mdast types.

A shortened summary also gets compact heading and block spacing, so a Purpose heading in a list card reads as a label rather than a section break.
