---
lat:
  mode: explanation
---

# Themed home layout design concepts

The design concepts behind Sway's themed public landing page layouts.

## DefaultHomeLayout

Presents the default Sway landing page as a balanced civic workspace that keeps passkey sign-in immediately reachable above the fold on both mobile and desktop viewports.

On desktop (`lg:grid-cols-12`), the hero statement and three horizontal value-proposition cards occupy a seven-column reading column on the left while [[app/frontend/components/auth/PasskeyPanel.tsx#PasskeyPanel]] spans a five-column rail on the right. On mobile and tablet viewports, the single-column DOM order places the sign-in panel directly beneath the hero statement and above the three feature cards so returning and new voters can authenticate without scrolling past secondary copy.

## CornerstoreHomeLayout

Presents the public landing page as a bold neighbourhood poster with three concise civic promises alongside passkey sign-in.

[[app/frontend/styles/themes/cornerstore.css]] combines Protocol’s Mozilla Text, Mozilla Headline and blue surfaces with square poster frames and hard offset shadows. Alfa Slab One marks the highlighted word in the home headline, bill mastheads and vote blocks. The two-column layout gives sign-in equal prominence on wide screens.

Its `PROMISES` list stays unordered because the three statements describe parallel value propositions rather than sequential steps.

## MonochromeHomeLayout

Presents the public landing page as a high-contrast editorial sheet with pure black and white ink aesthetics.

A single-column reading column is bounded by a 65-character measure and a 900-pixel container. Narrative hero copy introduces civic participation, followed by a civic tally specimen contrasting solid and double-bordered hatched bars for color-independent vote comprehension, with passkey authentication anchored below.

## ProtocolHomeLayout

[[app/frontend/components/home/layouts/ProtocolHomeLayout.tsx#ProtocolHomeLayout]] pairs the campaign headline with passkey sign-in. The three steps follow sign-in in reading order so returning voters can reach it quickly on narrow screens.

[[app/frontend/styles/themes/protocol.css]] draws on [Mozilla Protocol](https://github.com/mozilla/protocol/blob/main/assets/sass/protocol/includes/themes/_mozilla.scss). Mozilla Headline and Mozilla Text separate headings from reading text. The campaign headline uses a single foreground color. Actions and focus rings use the blue from [[app/frontend/styles/themes/sway.css]] for each mode. Navy text and dark surfaces keep green reserved for success and For votes.
