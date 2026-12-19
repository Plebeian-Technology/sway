import { existsSync } from "node:fs";
import { readFile, writeFile } from "node:fs/promises";
import { setTimeout as delay } from "node:timers/promises";
import { chromium } from "playwright-core";

const origin = "https://baltimore.legistar.com";
const directory = "tmp/baltimore-readers";
const limit = 32 * 1024 * 1024;

function attachment(href) {
    if (!URL.canParse(href)) return false;
    const url = new URL(href);
    if (url.username || url.password) return false;
    if (url.origin === origin && url.pathname.toLowerCase() === "/view.ashx") {
        return url.searchParams.get("M") === "F" && /^\d+$/.test(url.searchParams.get("ID"));
    }
    return url.origin === "https://baltimore.legistar1.com" && /^\/baltimore\/attachments\/[\w-]+\.pdf$/i.test(url.pathname);
}

export function selectReader(links) {
    const readings = [new Set(), new Set(), new Set()];
    for (const { text, href } of links) {
        const match = /\b(1st|2nd|3rd|first|second|third)\s+reader\b/i.exec(text);
        if (!match || !attachment(href)) continue;
        const index = ["1st", "2nd", "3rd", "first", "second", "third"].indexOf(match[1].toLowerCase()) % 3;
        readings[index].add(href);
    }
    const latest = readings.findLast((urls) => urls.size);
    if (latest?.size === 1) return latest.values().next().value;
}

function checkStatus(status) {
    if (status !== 200) throw new Error(`Legistar HTTP ${status}. Stopping downloads.`);
}

async function download(href) {
    const response = await fetch(href, { redirect: "manual", signal: AbortSignal.timeout(30000) });
    checkStatus(response.status);
    const chunks = [];
    let bytes = 0;
    for await (const chunk of response.body) {
        bytes += chunk.length;
        if (bytes > limit) throw new Error("Reader exceeds 32 MiB");
        chunks.push(chunk);
    }
    const pdf = Buffer.concat(chunks);
    if (pdf.subarray(0, 5).toString() !== "%PDF-") throw new Error("Legistar did not return a PDF");
    return pdf;
}

// @lat: [[baltimore-readers#Recover Baltimore bill text]]
export async function collect(page, missing, folder = directory) {
    for (const [number, id] of Object.entries(missing)) {
        if (!/^\d{2}-\d{4}$/.test(number) || !Number.isSafeInteger(id) || id <= 0) throw new Error("Invalid matter");
        const file = `${folder}/${number}.pdf`;
        if (existsSync(file)) continue;
        console.log(`Checking ${number}`);
        await delay(1100);
        const response = await page.goto(`${origin}/Gateway.aspx?M=L&ID=${id}`, { waitUntil: "domcontentloaded" });
        if (response.status() === 403) {
            const reference = (await page.locator("body").innerText()).match(/Reference\s*#[\w.-]+/i);
            if (reference) console.warn(reference[0]);
        }
        checkStatus(response.status());
        const url = new URL(page.url());
        if (url.origin !== origin || url.pathname.toLowerCase() !== "/legislationdetail.aspx") {
            throw new Error("Expected a public Legistar detail page");
        }
        const numbers = await page.locator('[id$="lblFileNumber"], [id$="lblFile"], td, span').allTextContents();
        if (!numbers.some((value) => value.trim() === number)) throw new Error("Bill number did not match");
        const links = await page.locator("a[href]").evaluateAll((anchors) =>
            anchors.map((a) => ({ text: a.textContent, href: a.href })),
        );
        const href = selectReader(links);
        if (!href) {
            console.warn(`${number} needs manual review. No unique reader link.`);
            continue;
        }
        await delay(1100);
        await writeFile(file, await download(href), { flag: "wx" });
        console.log(`Saved ${file}`);
    }
}

if (import.meta.main) {
    if (process.env.LEGISTAR_ENABLED !== "true") throw new Error("Set LEGISTAR_ENABLED=true to enable public requests");
    const missing = JSON.parse(await readFile(`${directory}/missing.json`, "utf8"));
    const browser = await chromium.launch({ channel: "chrome" });
    try {
        const page = await browser.newPage({ javaScriptEnabled: false, serviceWorkers: "block" });
        await page.route("**/*", (route) => {
            const request = route.request();
            return request.isNavigationRequest() && new URL(request.url()).origin === origin
                ? route.continue()
                : route.abort();
        });
        await collect(page, missing);
    } finally {
        await browser.close();
    }
}
