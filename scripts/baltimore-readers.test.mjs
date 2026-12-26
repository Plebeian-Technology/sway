import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import test from "node:test";
import { mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";
import { collect, newReaderPage, selectReader, pauseUntil, withReaderLock } from "./baltimore-readers.mjs";

test("selects the highest unambiguous reader on the official site", () => {
    const first = { text: "26-0270 1st Reader", href: "https://baltimore.legistar.com/View.ashx?M=F&ID=25" };
    const second = { text: "2nd Reader.pdf", href: "https://baltimore.legistar1.com/baltimore/attachments/b.pdf" };
    assert.equal(selectReader([first, second, { ...first, text: "Testimony" }]), second.href);
    assert.equal(selectReader([first, { ...second, text: first.text }]), undefined);
    assert.equal(selectReader([{ ...first, href: "https://other.test/View.ashx?M=F&ID=25" }]), undefined);
    assert.equal(selectReader([{ ...first, text: "Written testimony" }]), undefined);
    const testimony = { ...second, text: "Written testimony on the 3rd Reader" };
    const other = { ...second, text: "26-0271~3rd Reader" };
    assert.equal(selectReader([first, testimony, other], "26-0270"), first.href);
    assert.equal(selectReader([{ ...first, text: "CCB-26-0270~1st Reader.pdf" }], "26-0270"), first.href);
});

test("Chrome checks the detail number, saves only missing files and stops on denial", async (t) => {
    const browser = await chromium.launch({ channel: "chrome" });
    t.after(() => browser.close());
    const folder = await mkdtemp(join(tmpdir(), "readers-"));
    t.after(() => rm(folder, { recursive: true }));
    const tab = await newReaderPage(browser);
    const page = {
        goto(href) {
            const url = new URL(href);
            assert.equal(url.pathname, "/Gateway.aspx");
            assert.equal(url.searchParams.get("M"), "L");
            url.pathname = "/LegislationDetail.aspx";
            return tab.goto(url.href);
        },
        evaluate: (...args) => tab.evaluate(...args),
        url: () => tab.url(),
        locator: (selector) => tab.locator(selector),
    };
    const identities = [];
    const requests = [];
    await tab.route("**/*", (route) => {
        const url = new URL(route.request().url());
        identities.push(route.request().headers()["user-agent"]);
        requests.push(url.searchParams.get("ID"));
        if (url.pathname === "/View.ashx") {
            assert.equal(route.request().resourceType(), "fetch");
            assert.equal(url.searchParams.get("M"), "F");
            return route.fulfill({ contentType: "application/pdf", body: "%PDF-1.7\n%%EOF" });
        }
        if (url.searchParams.get("ID") === "12") {
            return route.fulfill({ status: 403, contentType: "text/html", body: "Access denied" });
        }
        if (url.searchParams.get("ID") === "14") {
            return route.fulfill({ contentType: "text/html", body: '<span id="ctl00_lblFile2">26-0274</span>' });
        }
        return route.fulfill({
            contentType: "text/html",
            body: `<span id="ctl00_ContentPlaceHolder1_lblFile2">26-0270</span><span>26-0271</span>
                <span id="ctl00_ContentPlaceHolder1_lblAttachments2">1. <a href="View.ashx?M=F&amp;ID=36">26-0270~1st Reader</a></span>`,
        });
    });
    t.mock.method(globalThis, "fetch", () => assert.fail("PDF request left Chrome"));
    const waits = [];
    await collect(page, { "26-0270": { id: 10 } }, folder, (ms) => waits.push(ms));
    assert.deepEqual(waits, [5000, 5000]);
    assert.equal(await readFile(join(folder, "26-0270.pdf"), "utf8"), "%PDF-1.7\n%%EOF");
    await assert.rejects(collect(page, { "26-0270": { id: 10 }, "26-0271": { id: 11 } }, folder, async () => {}), /did not match/);
    await assert.rejects(collect(page, { "26-0272": { id: 12 }, "26-0273": { id: 13 } }, folder, async () => {}), /403/);
    await assert.rejects(collect(page, { "26-0274": { id: 14 } }, folder, async () => {}), /Missing readers for 26-0274/);
    await assert.rejects(withReaderLock(folder, () => assert.fail("sent during pause")), /paused/);
    assert.deepEqual(identities, requests.map(() => "Sway/1.0 (+https://sway.vote)"));
    assert.deepEqual(requests, ["10", "36", "11", "12", "14"]);
});

test("identifies direct attachment downloads as Sway", async (t) => {
    const folder = await mkdtemp(join(tmpdir(), "reader-identity-"));
    t.after(() => rm(folder, { recursive: true }));
    const href = "https://baltimore.legistar1.com/baltimore/attachments/b.pdf";
    const page = {
        goto: async () => ({ status: () => 200, headers: () => ({}) }),
        url: () => "https://baltimore.legistar.com/LegislationDetail.aspx",
        locator: () => ({
            allTextContents: async () => ["26-0270"],
            evaluateAll: async () => [{ text: "1st Reader", href }],
        }),
    };
    t.mock.method(globalThis, "fetch", (url, options) => {
        assert.equal(url, href);
        assert.equal(new Headers(options.headers).get("User-Agent"), "Sway/1.0 (+https://sway.vote)");
        assert.equal(options.redirect, "manual");
        return new Response("%PDF-1.7\n%%EOF");
    });
    await collect(page, { "26-0270": { id: 10 } }, folder, async () => {});
    assert.equal(await readFile(join(folder, "26-0270.pdf"), "utf8"), "%PDF-1.7\n%%EOF");
});

test("replaces only the tracked partial API download during browser fallback", async (t) => {
    const folder = await mkdtemp(join(tmpdir(), "reader-replacement-"));
    t.after(() => rm(folder, { recursive: true }));
    const number = "26-0270";
    const file = join(folder, `${number}.pdf`);
    const partial = "%PDF-1.7 partial";
    const complete = "%PDF-1.7\n%%EOF";
    const digest = createHash("sha256").update(partial).digest("hex");
    await writeFile(file, partial);
    await writeFile(join(folder, `${number}.api.sha256`), `public-v1:${digest}`);
    const missing = { [number]: { id: 10, replace_sha256: digest } };
    const page = {
        goto: async () => ({ status: () => 200, headers: () => ({}) }),
        url: () => "https://baltimore.legistar.com/LegislationDetail.aspx",
        locator: () => ({
            allTextContents: async () => [number],
            evaluateAll: async () => [{ text: "1st Reader", href: "https://baltimore.legistar.com/View.ashx?M=F&ID=36" }],
        }),
        evaluate: async () => Buffer.from(complete).toString("base64"),
    };

    const invalidDownload = (body) => ({ ...page, evaluate: async () => Buffer.from(body).toString("base64") });
    await assert.rejects(collect(invalidDownload(partial), missing, folder, async () => {}), /complete PDF/);
    assert.equal(await readFile(file, "utf8"), partial);

    await rm(file);
    const newCandidate = { [number]: { id: 10 } };
    await assert.rejects(collect(invalidDownload("%PDF-invalid\n%%EOF"), newCandidate, folder, async () => {}), /complete PDF/);
    await assert.rejects(readFile(file), { code: "ENOENT" });

    await writeFile(file, partial);
    await collect(page, missing, folder, async () => {});
    assert.equal(await readFile(file, "utf8"), complete);

    await writeFile(file, partial);
    await collect(
        {
            ...page,
            evaluate: async () => {
                await writeFile(file, "%PDF-1.7 manual replacement");
                return Buffer.from(complete).toString("base64");
            },
        },
        missing,
        folder,
        async () => {},
    );
    assert.equal(await readFile(file, "utf8"), "%PDF-1.7 manual replacement");
});

test("browser denials pause future runs and honor longer Retry-After deadlines", () => {
    const now = Date.parse("2026-12-19T10:00:00Z");
    assert.equal(pauseUntil(403, null, now), now + 900000);
    assert.equal(pauseUntil(429, "3600", now), now + 3600000);
    assert.equal(pauseUntil(503, "Sat, 19 Dec 2026 11:00:00 GMT", now), now + 3600000);
    assert.equal(pauseUntil(200, null, now), 0);
});

test("only one reader command can run in a checkout", async (t) => {
    const folder = await mkdtemp(join(tmpdir(), "reader-lock-"));
    t.after(() => rm(folder, { recursive: true }));
    await withReaderLock(folder, async () => {
        await assert.rejects(withReaderLock(folder, () => assert.fail("overlap")), { code: "EEXIST" });
    });
    await withReaderLock(folder, async () => {});
});
