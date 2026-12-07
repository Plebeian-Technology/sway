---
lat:
  mode: explanation
---

# How a bill summary is shown

A bill summary is Markdown, and every surface that shows one renders that Markdown rather than flattening it into a paragraph.

## Every surface renders the Markdown

Summaries arrive structured: [[llm-summaries#LLM bill summaries#Public summary content and source grounding]] asks for sections such as Purpose and Key Provisions, with lists under them. Flattening that text joins each heading onto the sentence after it and runs the list items together, which reads as one wall of text.

On the web, every surface goes through [[app/frontend/components/bill/layouts/LazyBillSummaryMarkdown.tsx]]: the bill detail layouts, the four bill-list layouts, the default bill card, the Banner layout's dek, the home feed and the partner embed. On mobile, [[mobile/src/components/Markdown.tsx#Markdown]] does the same job for the bill card, the bill screen and the feed. The legacy `NEWLINE` and `ENDING` markers some stored summaries still carry are normalized inside the renderer, so no caller strips them first.

The embed keeps its `brief_summary` key, because pages outside Sway load the widget, but [[app/serializers/embed_bill_resource.rb#EmbedBillResource]] now sends the summary unflattened. The server used to take the first paragraph, and with structured summaries that paragraph is a heading.

## A snippet keeps inline formatting in one paragraph

A list card, a dek, the embed and the mobile bill card have room for two or three lines, so they show a snippet: the summary's own Markdown, reduced to fit the container.

Nearly every summary opens with a Purpose heading, so a preview that kept headings would start each card with the same label and spend a line on it. A snippet drops the headings and joins the text of paragraphs, list items and quotes into one paragraph, keeping bold, italics, links and code inline. Code blocks and tables are dropped, because they cannot be shortened into a sentence. [[app/frontend/components/bill/remarkSnippet.ts#snippetTree]] does this on the web and [[mobile/src/utils/markdownTree.ts#snippetTree]] on mobile.

A single paragraph is also what makes the line clamp work. A CSS line clamp applies to one block's lines, not across several blocks, and React Native's `numberOfLines` applies to one text element. Each caller names its line count, so no snippet can overflow its container whatever the summary holds.

Full summaries keep their structure: the bill page, the web feed, and mobile's collapsed previews that open with Show more.

## A snippet is cut on the parsed tree

The snippet is cut to a character budget on the parsed tree, not the source text, before it is clamped.

Cutting the source string would split a link or an emphasis marker and leave raw syntax on screen. [[app/frontend/components/bill/remarkSnippet.ts#truncateMarkdownTree]] counts only the text a reader sees, keeps a link or code span whole once it starts inside the budget, ends a cut text at a word boundary, and marks the cut with an ellipsis. It follows the same rules as mobile's [[mobile/src/utils/markdownTree.ts#truncateMarkdown]] ([[mobile-markdown-rendering#Parsing and truncation]]). The web copy works on a minimal node shape because the web package does not depend on the mdast types. The budget keeps the rendered text short, and the line clamp covers what a budget cannot predict, such as narrow screens and long words.
