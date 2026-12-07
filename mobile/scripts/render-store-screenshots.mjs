#!/usr/bin/env node
// Renders 6.7" iOS App Store screenshots (1290x2796, sRGB RGB without alpha)
// into mobile/assets/store/ios-screenshots/ and web-sized copies into public/images/mobile/.
// Pass --raw-dir <dir> to wrap real simulator/device PNG captures inside the same marketing frame.
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MOBILE_DIR = path.resolve(__dirname, "..");
const REPO_DIR = path.resolve(MOBILE_DIR, "..");
const IOS_OUT_DIR = path.join(MOBILE_DIR, "assets/store/ios-screenshots");
const WEB_OUT_DIR = path.join(REPO_DIR, "public/images/mobile");
const FONTS_DIR = path.join(MOBILE_DIR, "assets/fonts");
const LOGO_PATH = path.join(MOBILE_DIR, "assets/sway-logo.png");
const ICON_PATH = path.join(MOBILE_DIR, "assets/store/app-icon-1024.png");
const FLAGS_DIR = path.join(REPO_DIR, "public/images/flags");

const WIDTH = 1290;
const HEIGHT = 2796;

const CHROME_CANDIDATES = [
    process.env.CHROME_BIN,
    "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
    "/Applications/Chromium.app/Contents/MacOS/Chromium",
].filter(Boolean);

function findChrome() {
    for (const candidate of CHROME_CANDIDATES) {
        if (fs.existsSync(candidate)) return candidate;
    }
    throw new Error("Could not find Chrome/Chromium. Set CHROME_BIN to its binary path.");
}

function fileDataUri(filePath, mime) {
    const data = fs.readFileSync(filePath).toString("base64");
    return `data:${mime};base64,${data}`;
}

function parseArgs(argv) {
    let rawDir = null;
    let skipWeb = false;
    for (let i = 0; i < argv.length; i += 1) {
        if (argv[i] === "--raw-dir" && argv[i + 1]) {
            rawDir = path.resolve(argv[i + 1]);
            i += 1;
        } else if (argv[i] === "--skip-web") {
            skipWeb = true;
        }
    }
    return { rawDir, skipWeb };
}

const logoUri = fileDataUri(LOGO_PATH, "image/png");
const baltimoreFlagUri = fileDataUri(path.join(FLAGS_DIR, "baltimore-maryland-united_states.svg"), "image/svg+xml");
const marylandFlagUri = fileDataUri(path.join(FLAGS_DIR, "maryland-maryland-united_states.svg"), "image/svg+xml");
const congressFlagUri = fileDataUri(path.join(FLAGS_DIR, "congress-congress-united_states.svg"), "image/svg+xml");

const fontFaces = `
@font-face {
    font-family: "OpenSans";
    font-weight: 300;
    src: url("file://${path.join(FONTS_DIR, "OpenSans-Light.ttf")}") format("truetype");
}
@font-face {
    font-family: "OpenSans";
    font-weight: 400;
    src: url("file://${path.join(FONTS_DIR, "OpenSans-Regular.ttf")}") format("truetype");
}
@font-face {
    font-family: "OpenSans";
    font-weight: 600;
    src: url("file://${path.join(FONTS_DIR, "OpenSans-SemiBold.ttf")}") format("truetype");
}
`;

function appHeader(title) {
    return `
        <div class="status-bar">
            <span class="status-time">9:41</span>
            <div class="dynamic-island"></div>
            <div class="status-icons">
                <span class="signal"></span>
                <span class="battery"></span>
            </div>
        </div>
        <div class="brand-header">
            <div class="hamburger"><span></span><span></span><span></span></div>
            <img class="brand-logo" src="${logoUri}" alt="" />
            <div class="brand-title">${title}</div>
        </div>
    `;
}

const SEARCH_SVG = `<svg width="34" height="34" viewBox="0 0 24 24" fill="none" stroke="#636b73" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>`;

const SLIDES = [
    {
        file: "01-feed.png",
        webFile: "screenshot-01-feed.png",
        kicker: "YOUR CIVIC FEED",
        headline: "Follow legislation\nwhere you live",
        subtitle: "See Bill of the Month releases, legislator votes, and local group positions in one timeline.",
        bgGradient: "linear-gradient(165deg, #1b3b94 0%, #3260db 55%, #4d78eb 100%)",
        screenHtml: `
            ${appHeader("Feed")}
            <div class="screen-body">
                <div class="search-bar">
                    <div class="search-input-box">
                        ${SEARCH_SVG}
                        <span class="search-placeholder-text">Search bills, legislators, or groups…</span>
                    </div>
                </div>
                <div class="date-heading">Today</div>

                <div class="feed-item">
                    <div class="avatar-flag"><img src="${baltimoreFlagUri}" alt="" /></div>
                    <div class="feed-content">
                        <div class="feed-meta"><strong>Baltimore</strong> released the Bill of the Month</div>
                        <div class="bill-card">
                            <div class="bill-id-row">
                                <span class="pill-blue">CB-26-0142</span>
                                <span class="status-tag">In Committee</span>
                            </div>
                            <div class="bill-title">Waterfront Stormwater &amp; Green Corridor Act</div>
                            <div class="bill-summary">Requires permeable capture basins on new commercial waterfront parcels and funds neighborhood tree plantings across Flood Zone A.</div>
                            <div class="card-actions">
                                <span class="btn-primary-sm">Go vote</span>
                                <span class="btn-outline-sm">Share bill</span>
                            </div>
                        </div>
                        <div class="counts-row"><span>184 viewed</span><span>·</span><span>27 shared</span></div>
                    </div>
                </div>

                <div class="feed-item">
                    <div class="avatar-circle">MP</div>
                    <div class="feed-content">
                        <div class="feed-meta"><strong>Del. Maya Patel</strong> voted on a bill you voted on</div>
                        <div class="feed-sub">Delegate, District 46, Maryland</div>
                        <div class="vote-compare">
                            <span class="badge-agree">You agreed</span>
                            <span class="vote-detail">Both voted For · HB-204 Transit Expansion</span>
                        </div>
                    </div>
                </div>

                <div class="date-heading">Yesterday</div>

                <div class="feed-item">
                    <div class="avatar-flag"><img src="${marylandFlagUri}" alt="" /></div>
                    <div class="feed-content">
                        <div class="feed-meta"><strong>Maryland Renters United</strong> supports a Maryland bill</div>
                        <div class="bill-card compact">
                            <div class="bill-id-row">
                                <span class="pill-blue">HB-512</span>
                                <span class="badge-for">Support</span>
                            </div>
                            <div class="bill-title">Tenant Right to Counsel Funding Extension</div>
                        </div>
                    </div>
                </div>

                <div class="feed-item">
                    <div class="avatar-flag"><img src="${congressFlagUri}" alt="" /></div>
                    <div class="feed-content">
                        <div class="feed-meta"><strong>U.S. Congress</strong> released a Bill of the Month</div>
                        <div class="bill-card compact">
                            <div class="bill-id-row">
                                <span class="pill-blue">H.R. 2841</span>
                                <span class="status-tag">Passed House</span>
                            </div>
                            <div class="bill-title">Clean Rail &amp; Northeast Corridor Modernization Act</div>
                        </div>
                    </div>
                </div>
            </div>
        `,
    },
    {
        file: "02-bill-of-the-month.png",
        webFile: "screenshot-02-bill-of-the-month.png",
        kicker: "BILL OF THE MONTH",
        headline: "Vote on the same bills\nyour reps see",
        subtitle: "Read clear, source-backed summaries and cast your For or Against vote in seconds.",
        bgGradient: "linear-gradient(165deg, #16306e 0%, #274db8 55%, #3260db 100%)",
        screenHtml: `
            ${appHeader("Bill of the Month")}
            <div class="screen-body padded">
                <div class="locale-picker">
                    <span>Baltimore, Maryland, United States</span>
                    <span class="chevron">›</span>
                </div>

                <div class="hero-card">
                    <div class="hero-top">
                        <span class="pill-blue">CB-26-0142</span>
                        <span class="pill-muted">Baltimore City Council</span>
                    </div>
                    <div class="hero-title">Waterfront Stormwater &amp; Green Corridor Act</div>
                    <div class="hero-sponsor">Sponsored by Councilwoman Odette Ramos · District 14</div>

                    <div class="tabs-bar">
                        <span class="tab active">Summary</span>
                        <span class="tab">Scores</span>
                        <span class="tab">Positions</span>
                        <span class="tab">Testimony</span>
                    </div>

                    <div class="summary-block">
                        <div class="summary-heading">What changes</div>
                        <p>Establishes a dedicated stormwater capture standard for developments over 5,000 sq ft near the Patapsco watershed and publishes quarterly compliance reports.</p>
                        <div class="summary-heading">Who is affected</div>
                        <p>Applies to new commercial permits issued after July 1; residential renovations and small businesses under 5,000 sq ft are exempt.</p>
                    </div>
                </div>

                <div class="vote-card">
                    <div class="vote-prompt">How would you vote on this bill?</div>
                    <div class="vote-buttons">
                        <div class="vote-btn for">✓ Support</div>
                        <div class="vote-btn against">✕ Oppose</div>
                    </div>
                    <div class="score-bar-wrap">
                        <div class="score-bar-labels">
                            <span class="for-text">78% Support</span>
                            <span class="against-text">22% Oppose</span>
                        </div>
                        <div class="score-bar">
                            <div class="score-fill-for" style="width: 78%"></div>
                            <div class="score-fill-against" style="width: 22%"></div>
                        </div>
                    </div>
                </div>
            </div>
        `,
    },
    {
        file: "03-legislators.png",
        webFile: "screenshot-03-legislators.png",
        kicker: "ACCOUNTABILITY TRACKING",
        headline: "Compare your votes\nwith your reps",
        subtitle: "See your agreement score with every city, state, and federal official representing your address.",
        bgGradient: "linear-gradient(165deg, #144634 0%, #1f7a45 58%, #2e9458 100%)",
        screenHtml: `
            ${appHeader("Legislators")}
            <div class="screen-body padded">
                <div class="locale-picker">
                    <span>Maryland, United States</span>
                    <span class="chevron">›</span>
                </div>

                <div class="segmented">
                    <span class="seg active">Your Reps</span>
                    <span class="seg">All</span>
                    <span class="seg">Past</span>
                </div>

                <div class="rep-card">
                    <div class="rep-row">
                        <div class="rep-avatar blue">MP</div>
                        <div class="rep-info">
                            <div class="rep-name">Del. Maya Patel</div>
                            <div class="rep-sub">Delegate · District 46 · Democrat</div>
                        </div>
                        <div class="score-pill high">84%</div>
                    </div>
                    <div class="rep-meter">
                        <div class="meter-track"><div class="meter-fill" style="width: 84%"></div></div>
                        <div class="meter-caption">Agreed on 16 of 19 votes with you</div>
                    </div>
                </div>

                <div class="rep-card">
                    <div class="rep-row">
                        <div class="rep-avatar navy">CR</div>
                        <div class="rep-info">
                            <div class="rep-name">Sen. Carlos Ruiz</div>
                            <div class="rep-sub">Senator · District 46 · Democrat</div>
                        </div>
                        <div class="score-pill mid">68%</div>
                    </div>
                    <div class="rep-meter">
                        <div class="meter-track"><div class="meter-fill" style="width: 68%"></div></div>
                        <div class="meter-caption">Agreed on 13 of 19 votes with you</div>
                    </div>
                </div>

                <div class="rep-card">
                    <div class="rep-row">
                        <div class="rep-avatar teal">EW</div>
                        <div class="rep-info">
                            <div class="rep-name">Del. Elena Wright</div>
                            <div class="rep-sub">Delegate · District 46 · Independent</div>
                        </div>
                        <div class="score-pill high">91%</div>
                    </div>
                    <div class="rep-meter">
                        <div class="meter-track"><div class="meter-fill" style="width: 91%"></div></div>
                        <div class="meter-caption">Agreed on 10 of 11 votes with you</div>
                    </div>
                </div>

                <div class="rep-card">
                    <div class="rep-row">
                        <div class="rep-avatar blue">JB</div>
                        <div class="rep-info">
                            <div class="rep-name">Del. Jordan Brooks</div>
                            <div class="rep-sub">Delegate · District 46 · Democrat</div>
                        </div>
                        <div class="score-pill high">79%</div>
                    </div>
                    <div class="rep-meter">
                        <div class="meter-track"><div class="meter-fill" style="width: 79%"></div></div>
                        <div class="meter-caption">Agreed on 15 of 19 votes with you</div>
                    </div>
                </div>
            </div>
        `,
    },
    {
        file: "04-bills.png",
        webFile: "screenshot-04-bills.png",
        kicker: "LOCAL, STATE & FEDERAL",
        headline: "Browse every bill\nacross jurisdictions",
        subtitle: "Switch between Baltimore City, State of Maryland, and U.S. Congress — filter by topic or session.",
        bgGradient: "linear-gradient(165deg, #1e2a4a 0%, #2b3f73 55%, #3260db 100%)",
        screenHtml: `
            ${appHeader("Bills")}
            <div class="screen-body padded">
                <div class="locale-picker">
                    <span>U.S. Congress</span>
                    <span class="chevron">›</span>
                </div>

                <div class="chips-row">
                    <span class="chip active">All</span>
                    <span class="chip">Housing</span>
                    <span class="chip">Transit</span>
                    <span class="chip">Environment</span>
                    <span class="chip">Budget</span>
                </div>

                <div class="bill-list-card">
                    <div class="bill-id-row">
                        <span class="pill-blue">H.R. 2841</span>
                        <span class="badge-for">You voted For</span>
                    </div>
                    <div class="bill-title">Clean Rail &amp; Northeast Corridor Modernization Act</div>
                    <div class="bill-list-meta">Passed House · 119th Congress</div>
                </div>

                <div class="bill-list-card">
                    <div class="bill-id-row">
                        <span class="pill-blue">S. 1194</span>
                        <span class="status-tag">In Committee</span>
                    </div>
                    <div class="bill-title">Community Broadband &amp; Municipal Fiber Access Act</div>
                    <div class="bill-list-meta">Commerce Committee · 119th Congress</div>
                </div>

                <div class="bill-list-card">
                    <div class="bill-id-row">
                        <span class="pill-blue">H.R. 3102</span>
                        <span class="badge-against">You voted Against</span>
                    </div>
                    <div class="bill-title">Federal Permitting Streamline &amp; Review Act</div>
                    <div class="bill-list-meta">Floor vote scheduled · 119th Congress</div>
                </div>

                <div class="bill-list-card">
                    <div class="bill-id-row">
                        <span class="pill-blue">S. 1420</span>
                        <span class="badge-for">You voted For</span>
                    </div>
                    <div class="bill-title">Neighborhood Clean Water Infrastructure Grants Act</div>
                    <div class="bill-list-meta">Passed Senate · 119th Congress</div>
                </div>

                <div class="flag-strip">
                    <img src="${baltimoreFlagUri}" alt="" />
                    <img src="${marylandFlagUri}" alt="" />
                    <img src="${congressFlagUri}" alt="" />
                    <span>City · State · Federal</span>
                </div>
            </div>
        `,
    },
    {
        file: "05-organizations.png",
        webFile: null,
        kicker: "CIVIC ORGANIZATIONS",
        headline: "See where trusted\nlocal groups stand",
        subtitle: "Follow neighborhood associations and civic groups to read their positions beside each bill.",
        bgGradient: "linear-gradient(165deg, #2b3035 0%, #3260db 68%, #4d78eb 100%)",
        screenHtml: `
            ${appHeader("Organizations")}
            <div class="screen-body padded">
                <div class="locale-picker">
                    <span>Baltimore, Maryland, United States</span>
                    <span class="chevron">›</span>
                </div>

                <div class="org-card">
                    <div class="org-top">
                        <div class="org-badge">BG</div>
                        <div class="org-info">
                            <div class="org-name">Baltimore Green Coalition</div>
                            <div class="org-meta">14 bill positions · Environment &amp; Transit</div>
                        </div>
                        <span class="follow-btn following">Following</span>
                    </div>
                    <div class="org-note">Recently supported CB-26-0142 Waterfront Stormwater &amp; Green Corridor Act.</div>
                </div>

                <div class="org-card">
                    <div class="org-top">
                        <div class="org-badge alt">MR</div>
                        <div class="org-info">
                            <div class="org-name">Maryland Renters United</div>
                            <div class="org-meta">22 bill positions · Housing</div>
                        </div>
                        <span class="follow-btn">Follow</span>
                    </div>
                    <div class="org-note">Recently supported HB-512 Tenant Right to Counsel Funding Extension.</div>
                </div>

                <div class="org-card">
                    <div class="org-top">
                        <div class="org-badge dark">BC</div>
                        <div class="org-info">
                            <div class="org-name">Bikemore</div>
                            <div class="org-meta">19 bill positions · Safe Streets</div>
                        </div>
                        <span class="follow-btn following">Following</span>
                    </div>
                    <div class="org-note">Published testimony on Complete Streets budget oversight.</div>
                </div>

                <div class="org-card">
                    <div class="org-top">
                        <div class="org-badge">CB</div>
                        <div class="org-info">
                            <div class="org-name">Chesapeake Bay Foundation</div>
                            <div class="org-meta">11 bill positions · Watershed Health</div>
                        </div>
                        <span class="follow-btn">Follow</span>
                    </div>
                    <div class="org-note">Endorsed stormwater capture standards across Maryland waterways.</div>
                </div>
            </div>
        `,
    },
];

function buildHtml(slide, rawImageUri) {
    const headlineHtml = slide.headline.replace(/\n/g, "<br/>");
    const phoneInner = rawImageUri
        ? `<img class="raw-capture" src="${rawImageUri}" alt="" />`
        : slide.screenHtml;

    return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<style>
${fontFaces}
* { box-sizing: border-box; margin: 0; padding: 0; }
html, body {
    width: ${WIDTH}px;
    height: ${HEIGHT}px;
    overflow: hidden;
    font-family: "OpenSans", -apple-system, BlinkMacSystemFont, sans-serif;
    background: ${slide.bgGradient};
    color: #ffffff;
}
.canvas {
    width: ${WIDTH}px;
    height: ${HEIGHT}px;
    display: flex;
    flex-direction: column;
    align-items: center;
    padding: 132px 84px 0 84px;
    position: relative;
}
.kicker {
    font-size: 32px;
    font-weight: 600;
    letter-spacing: 3.5px;
    color: rgba(255, 255, 255, 0.84);
    margin-bottom: 24px;
    text-align: center;
}
.headline {
    font-size: 92px;
    line-height: 1.08;
    font-weight: 600;
    text-align: center;
    letter-spacing: -1.5px;
    margin-bottom: 30px;
}
.subtitle {
    font-size: 40px;
    line-height: 1.38;
    font-weight: 400;
    color: rgba(255, 255, 255, 0.9);
    text-align: center;
    max-width: 1040px;
    margin-bottom: 72px;
}
.phone-frame {
    width: 1030px;
    flex: 1;
    background: #11161d;
    border-radius: 112px 112px 0 0;
    padding: 26px 26px 0 26px;
    box-shadow: 0 36px 96px rgba(8, 16, 40, 0.48), 0 0 0 4px rgba(255, 255, 255, 0.18);
    display: flex;
    flex-direction: column;
}
.phone-screen {
    flex: 1;
    background: #f7f9fc;
    border-radius: 88px 88px 0 0;
    overflow: hidden;
    color: #363636;
    display: flex;
    flex-direction: column;
}
.raw-capture {
    width: 100%;
    height: 100%;
    object-fit: cover;
    object-position: top center;
}
.status-bar {
    background: #3260db;
    color: #ffffff;
    height: 106px;
    padding: 28px 54px 0 54px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 32px;
    font-weight: 600;
}
.dynamic-island {
    width: 240px;
    height: 60px;
    background: #0b0e13;
    border-radius: 36px;
}
.status-icons {
    display: flex;
    align-items: center;
    gap: 16px;
}
.signal {
    width: 34px;
    height: 22px;
    border-right: 6px solid #fff;
    border-bottom: 6px solid #fff;
    border-radius: 3px;
}
.battery {
    width: 52px;
    height: 26px;
    border: 3px solid #fff;
    border-radius: 7px;
    background: linear-gradient(90deg, #fff 82%, transparent 82%);
}
.brand-header {
    background: #3260db;
    color: #ffffff;
    padding: 20px 36px 28px 36px;
    display: flex;
    align-items: center;
    gap: 24px;
}
.hamburger {
    width: 48px;
    display: flex;
    flex-direction: column;
    gap: 9px;
}
.hamburger span {
    display: block;
    height: 5px;
    border-radius: 3px;
    background: #ffffff;
}
.brand-logo {
    width: 68px;
    height: 68px;
    border-radius: 16px;
}
.brand-title {
    font-size: 42px;
    font-weight: 600;
}
.screen-body {
    flex: 1;
    background: #f7f9fc;
    display: flex;
    flex-direction: column;
}
.screen-body.padded {
    padding: 32px;
    gap: 26px;
}
.search-bar {
    background: #ffffff;
    border-bottom: 2px solid #dee2e6;
    padding: 24px 32px;
}
.search-input-box {
    display: flex;
    align-items: center;
    gap: 18px;
    background: #f1f3f5;
    border: 2px solid #dee2e6;
    border-radius: 16px;
    padding: 18px 24px;
}
.search-placeholder-text {
    font-size: 30px;
    color: #636b73;
}
.date-heading {
    font-size: 28px;
    font-weight: 600;
    color: #363636;
    padding: 30px 32px 14px 32px;
    border-bottom: 2px solid #dee2e6;
}
.feed-item {
    display: flex;
    gap: 24px;
    padding: 28px 32px;
    border-bottom: 2px solid #e9ecef;
    background: #ffffff;
}
.avatar-flag {
    width: 92px;
    height: 92px;
    border-radius: 18px;
    background: #eaf0fe;
    padding: 10px;
    display: flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
}
.avatar-flag img {
    width: 100%;
    height: 100%;
    object-fit: contain;
}
.avatar-circle {
    width: 92px;
    height: 92px;
    border-radius: 46px;
    background: #eaf0fe;
    color: #3260db;
    font-size: 32px;
    font-weight: 600;
    display: flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
    border: 2px solid #dee2e6;
}
.feed-content {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 14px;
}
.feed-meta {
    font-size: 30px;
    line-height: 1.35;
    color: #363636;
}
.feed-sub {
    font-size: 25px;
    color: #636b73;
}
.bill-card {
    background: #f7f9fc;
    border: 2px solid #dee2e6;
    border-radius: 20px;
    padding: 24px;
    display: flex;
    flex-direction: column;
    gap: 16px;
}
.bill-card.compact {
    padding: 20px 24px;
}
.bill-id-row {
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 16px;
}
.pill-blue {
    background: #eaf0fe;
    color: #3260db;
    font-weight: 600;
    font-size: 24px;
    padding: 8px 18px;
    border-radius: 12px;
}
.pill-muted {
    background: #e9ecef;
    color: #636b73;
    font-weight: 600;
    font-size: 24px;
    padding: 8px 18px;
    border-radius: 12px;
}
.status-tag {
    font-size: 24px;
    color: #636b73;
    font-weight: 600;
}
.bill-title {
    font-size: 31px;
    font-weight: 600;
    line-height: 1.3;
    color: #212529;
}
.bill-summary {
    font-size: 26px;
    line-height: 1.45;
    color: #495057;
}
.card-actions {
    display: flex;
    gap: 16px;
    margin-top: 4px;
}
.btn-primary-sm {
    background: #3260db;
    color: #ffffff;
    font-size: 26px;
    font-weight: 600;
    padding: 14px 28px;
    border-radius: 14px;
}
.btn-outline-sm {
    background: #ffffff;
    color: #3260db;
    border: 2px solid #3260db;
    font-size: 26px;
    font-weight: 600;
    padding: 14px 28px;
    border-radius: 14px;
}
.counts-row {
    display: flex;
    gap: 14px;
    font-size: 24px;
    color: #636b73;
}
.vote-compare {
    display: flex;
    align-items: center;
    gap: 16px;
    flex-wrap: wrap;
}
.badge-agree, .badge-for {
    background: #f2faf5;
    color: #1f7a45;
    border: 2px solid #b7e4c7;
    font-size: 24px;
    font-weight: 600;
    padding: 8px 18px;
    border-radius: 999px;
}
.badge-against {
    background: #fdf2f3;
    color: #c62b38;
    border: 2px solid #f5c2c7;
    font-size: 24px;
    font-weight: 600;
    padding: 8px 18px;
    border-radius: 999px;
}
.vote-detail {
    font-size: 25px;
    color: #495057;
}
.locale-picker {
    background: #eaf0fe;
    border: 2px solid #3260db;
    border-radius: 22px;
    padding: 24px 30px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    font-size: 31px;
    font-weight: 600;
    color: #212529;
}
.chevron {
    color: #3260db;
    font-size: 42px;
}
.hero-card, .vote-card, .rep-card, .bill-list-card, .org-card {
    background: #ffffff;
    border: 2px solid #dee2e6;
    border-radius: 26px;
    padding: 32px;
    display: flex;
    flex-direction: column;
    gap: 20px;
    box-shadow: 0 8px 24px rgba(15, 23, 42, 0.05);
}
.hero-top {
    display: flex;
    align-items: center;
    gap: 16px;
}
.hero-title {
    font-size: 42px;
    line-height: 1.2;
    font-weight: 600;
    color: #212529;
}
.hero-sponsor {
    font-size: 27px;
    color: #636b73;
}
.tabs-bar {
    display: flex;
    gap: 10px;
    background: #f1f3f5;
    padding: 8px;
    border-radius: 16px;
}
.tab {
    flex: 1;
    text-align: center;
    padding: 14px 10px;
    font-size: 26px;
    font-weight: 600;
    color: #636b73;
    border-radius: 12px;
}
.tab.active {
    background: #ffffff;
    color: #3260db;
    box-shadow: 0 2px 8px rgba(0, 0, 0, 0.08);
}
.summary-block {
    display: flex;
    flex-direction: column;
    gap: 14px;
    font-size: 28px;
    line-height: 1.48;
    color: #363636;
}
.summary-heading {
    font-size: 28px;
    font-weight: 600;
    color: #212529;
    margin-top: 6px;
}
.vote-prompt {
    font-size: 31px;
    font-weight: 600;
    color: #212529;
}
.vote-buttons {
    display: flex;
    gap: 20px;
}
.vote-btn {
    flex: 1;
    text-align: center;
    padding: 26px;
    border-radius: 18px;
    font-size: 32px;
    font-weight: 600;
    color: #ffffff;
}
.vote-btn.for { background: #1f7a45; }
.vote-btn.against { background: #c62b38; }
.score-bar-wrap {
    display: flex;
    flex-direction: column;
    gap: 12px;
}
.score-bar-labels {
    display: flex;
    justify-content: space-between;
    font-size: 26px;
    font-weight: 600;
}
.for-text { color: #1f7a45; }
.against-text { color: #c62b38; }
.score-bar {
    height: 22px;
    border-radius: 12px;
    overflow: hidden;
    display: flex;
}
.score-fill-for { background: #1f7a45; }
.score-fill-against { background: #c62b38; }
.segmented {
    display: flex;
    background: #e9ecef;
    padding: 8px;
    border-radius: 18px;
}
.seg {
    flex: 1;
    text-align: center;
    padding: 16px;
    font-size: 28px;
    font-weight: 600;
    color: #636b73;
    border-radius: 14px;
}
.seg.active {
    background: #3260db;
    color: #ffffff;
}
.rep-row {
    display: flex;
    align-items: center;
    gap: 22px;
}
.rep-avatar {
    width: 96px;
    height: 96px;
    border-radius: 48px;
    color: #ffffff;
    font-size: 34px;
    font-weight: 600;
    display: flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
}
.rep-avatar.blue { background: #3260db; }
.rep-avatar.navy { background: #26466d; }
.rep-avatar.teal { background: #0b7285; }
.rep-info { flex: 1; }
.rep-name {
    font-size: 34px;
    font-weight: 600;
    color: #212529;
}
.rep-sub {
    font-size: 25px;
    color: #636b73;
    margin-top: 4px;
}
.score-pill {
    font-size: 34px;
    font-weight: 600;
    padding: 14px 24px;
    border-radius: 18px;
}
.score-pill.high {
    background: #f2faf5;
    color: #1f7a45;
}
.score-pill.mid {
    background: #fff8e8;
    color: #8a5a00;
}
.rep-meter {
    display: flex;
    flex-direction: column;
    gap: 10px;
}
.meter-track {
    height: 18px;
    border-radius: 10px;
    background: #e9ecef;
    overflow: hidden;
}
.meter-fill {
    height: 100%;
    background: #1f7a45;
    border-radius: 10px;
}
.meter-caption {
    font-size: 25px;
    color: #636b73;
}
.chips-row {
    display: flex;
    gap: 14px;
    flex-wrap: nowrap;
}
.chip {
    background: #ffffff;
    border: 2px solid #dee2e6;
    color: #495057;
    font-size: 26px;
    font-weight: 600;
    padding: 12px 24px;
    border-radius: 999px;
}
.chip.active {
    background: #3260db;
    border-color: #3260db;
    color: #ffffff;
}
.bill-list-meta {
    font-size: 25px;
    color: #636b73;
}
.flag-strip {
    margin-top: 8px;
    background: #ffffff;
    border: 2px solid #dee2e6;
    border-radius: 22px;
    padding: 24px 30px;
    display: flex;
    align-items: center;
    gap: 24px;
    font-size: 28px;
    font-weight: 600;
    color: #495057;
}
.flag-strip img {
    height: 52px;
    width: auto;
    border-radius: 6px;
    border: 1px solid #dee2e6;
}
.org-top {
    display: flex;
    align-items: center;
    gap: 20px;
}
.org-badge {
    width: 88px;
    height: 88px;
    border-radius: 20px;
    background: #eaf0fe;
    color: #3260db;
    font-size: 32px;
    font-weight: 600;
    display: flex;
    align-items: center;
    justify-content: center;
    flex-shrink: 0;
}
.org-badge.alt { background: #f2faf5; color: #1f7a45; }
.org-badge.dark { background: #e9ecef; color: #212529; }
.org-info { flex: 1; }
.org-name {
    font-size: 33px;
    font-weight: 600;
    color: #212529;
}
.org-meta {
    font-size: 25px;
    color: #636b73;
    margin-top: 4px;
}
.follow-btn {
    background: #3260db;
    color: #ffffff;
    font-size: 25px;
    font-weight: 600;
    padding: 14px 26px;
    border-radius: 14px;
}
.follow-btn.following {
    background: #eaf0fe;
    color: #3260db;
}
.org-note {
    font-size: 27px;
    line-height: 1.45;
    color: #495057;
}
</style>
</head>
<body>
    <div class="canvas">
        <div class="kicker">${slide.kicker}</div>
        <h1 class="headline">${headlineHtml}</h1>
        <p class="subtitle">${slide.subtitle}</p>
        <div class="phone-frame">
            <div class="phone-screen">
                ${phoneInner}
            </div>
        </div>
    </div>
</body>
</html>`;
}

function renderSlide(chromeBin, workDir, slide, rawDir) {
    let rawImageUri = null;
    if (rawDir) {
        const rawCandidate = path.join(rawDir, slide.file);
        if (fs.existsSync(rawCandidate)) {
            rawImageUri = fileDataUri(rawCandidate, "image/png");
        }
    }

    const htmlPath = path.join(workDir, `${slide.file}.html`);
    const outPath = path.join(IOS_OUT_DIR, slide.file);
    fs.writeFileSync(htmlPath, buildHtml(slide, rawImageUri));

    const profileDir = path.join(workDir, `profile-${slide.file}`);
    execFileSync(
        chromeBin,
        [
            "--headless=new",
            "--disable-gpu",
            "--no-sandbox",
            "--hide-scrollbars",
            "--force-device-scale-factor=1",
            `--user-data-dir=${profileDir}`,
            `--window-size=${WIDTH},${HEIGHT}`,
            `--screenshot=${outPath}`,
            `file://${htmlPath}`,
        ],
        { stdio: "pipe" },
    );
    return outPath;
}

function main() {
    const { rawDir, skipWeb } = parseArgs(process.argv.slice(2));
    const chromeBin = findChrome();
    fs.mkdirSync(IOS_OUT_DIR, { recursive: true });
    if (!skipWeb) fs.mkdirSync(WEB_OUT_DIR, { recursive: true });

    const workDir = fs.mkdtempSync(path.join(os.tmpdir(), "sway-store-shots-"));
    try {
        for (const slide of SLIDES) {
            const outPath = renderSlide(chromeBin, workDir, slide, rawDir);
            console.log(`rendered ${path.relative(REPO_DIR, outPath)}`);

            if (!skipWeb && slide.webFile) {
                const webOut = path.join(WEB_OUT_DIR, slide.webFile);
                execFileSync("/usr/bin/sips", ["-Z", "1120", outPath, "--out", webOut], { stdio: "pipe" });
                console.log(`resized  ${path.relative(REPO_DIR, webOut)}`);
            }
        }

        if (!skipWeb && fs.existsSync(ICON_PATH)) {
            const webIcon = path.join(WEB_OUT_DIR, "app-icon.png");
            execFileSync("/usr/bin/sips", ["-Z", "256", ICON_PATH, "--out", webIcon], { stdio: "pipe" });
            console.log(`resized  ${path.relative(REPO_DIR, webIcon)}`);
        }
    } finally {
        fs.rmSync(workDir, { recursive: true, force: true });
    }
}

main();
