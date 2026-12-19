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

export function selectReader(links, number) {
    const readings = [new Set(), new Set(), new Set()];
    for (const { text, href } of links) {
        const label = text.trim().replace(/^CCB[- ]+/i, "");
        const match = /^(?:(\d{2}-\d{4})[~\s-]+)?(1st|2nd|3rd|first|second|third)\s+reader(?:\.pdf)?$/i.exec(label);
        if (!match || (number && match[1] && match[1] !== number) || !attachment(href)) continue;
        const index = ["1st", "2nd", "3rd", "first", "second", "third"].indexOf(match[2].toLowerCase()) % 3;
        readings[index].add(href);
    }
    const latest = readings.findLast((urls) => urls.size);
    if (latest?.size === 1) return latest.values().next().value;
}

function checkStatus(status) {
    if (status !== 200) throw new Error(`Legistar HTTP ${status}. Stopping downloads.`);
}

async function fetchReader({ href, limit }) {
    const response = await fetch(href, { redirect: "manual", signal: AbortSignal.timeout(30000) });
    if (response.status !== 200) throw new Error(`Reader HTTP ${response.status}. Stopping downloads.`);
    const chunks = [];
    let bytes = 0;
    for await (const chunk of response.body) {
        bytes += chunk.length;
        if (bytes > limit) throw new Error("Reader exceeds 32 MiB");
        chunks.push(chunk);
    }
    return (await new Blob(chunks).bytes()).toBase64();
}

async function download(page, href) {
    const input = { href, limit };
    const encoded = new URL(href).origin === origin ? await page.evaluate(fetchReader, input) : await fetchReader(input);
    const pdf = Buffer.from(encoded, "base64");
    if (pdf.length > limit) throw new Error("Reader exceeds 32 MiB");
    if (pdf.subarray(0, 5).toString() !== "%PDF-") throw new Error("Legistar did not return a PDF");
    return pdf;
}

// @lat: [[baltimore-readers#Recover Baltimore bill text]]
export async function collect(page, missing, folder = directory) {
    const unresolved = [];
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
        const numbers = await page.locator('[id$="_lblFile2"]').allTextContents();
        if (numbers.length !== 1 || numbers[0].trim() !== number) throw new Error("Bill number did not match");
        const links = await page.locator('[id$="_lblAttachments2"] a[href]').evaluateAll((anchors) =>
            anchors.map((a) => ({ text: a.textContent, href: a.href })),
        );
        const href = selectReader(links, number);
        if (!href) {
            unresolved.push(number);
            console.warn(`${number} needs manual review. No unique reader link.`);
            continue;
        }
        await delay(1100);
        await writeFile(file, await download(page, href), { flag: "wx" });
        console.log(`Saved ${file}`);
    }
    if (unresolved.length) throw new Error(`Missing readers for ${unresolved.join(", ")}`);
}

if (import.meta.main) {
    if (process.env.LEGISTAR_ENABLED !== "true") throw new Error("Set LEGISTAR_ENABLED=true to enable public requests");
    const missing = JSON.parse(await readFile(`${directory}/missing.json`, "utf8"));
    const browser = await chromium.launch({ channel: "chrome", headless: false });
    try {
        const page = await browser.newPage();
        await collect(page, missing);
    } finally {
        await browser.close();
    }
}
