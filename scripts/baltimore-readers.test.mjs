import assert from "node:assert/strict";
import test from "node:test";
import { mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { chromium } from "playwright-core";
import { collect, selectReader } from "./baltimore-readers.mjs";

test("selects the highest unambiguous reader on the official site", () => {
    const first = { text: "26-0270 1st Reader", href: "https://baltimore.legistar.com/View.ashx?M=F&ID=25" };
    const second = { text: "2nd Reader.pdf", href: "https://baltimore.legistar1.com/baltimore/attachments/b.pdf" };
    assert.equal(selectReader([first, second, { ...first, text: "Testimony" }]), second.href);
    assert.equal(selectReader([first, { ...second, text: first.text }]), undefined);
    assert.equal(selectReader([{ ...first, href: "https://other.test/View.ashx?M=F&ID=25" }]), undefined);
    assert.equal(selectReader([{ ...first, text: "Written testimony" }]), undefined);
});

test("Chrome checks the detail number, saves only missing files and stops on denial", async (t) => {
    const browser = await chromium.launch({ channel: "chrome" });
    t.after(() => browser.close());
    const folder = await mkdtemp(join(tmpdir(), "readers-"));
    t.after(() => rm(folder, { recursive: true }));
    const tab = await browser.newPage({ javaScriptEnabled: false });
    const page = {
        goto(href) {
            const url = new URL(href);
            assert.equal(url.pathname, "/Gateway.aspx");
            assert.equal(url.searchParams.get("M"), "L");
            url.pathname = "/LegislationDetail.aspx";
            return tab.goto(url.href);
        },
        url: () => tab.url(),
        locator: (selector) => tab.locator(selector),
    };
    const requests = [];
    await tab.route("**/*", (route) => {
        const url = new URL(route.request().url());
        requests.push(url.searchParams.get("ID"));
        if (url.searchParams.get("ID") === "12") return route.fulfill({ status: 403, contentType: "text/html", body: "Access denied" });
        return route.fulfill({
            contentType: "text/html",
            body: '<span>26-0270</span><a href="/View.ashx?M=F&amp;ID=36">26-0270 1st Reader</a>',
        });
    });
    t.mock.method(globalThis, "fetch", async (href) => {
        assert.equal(href, "https://baltimore.legistar.com/View.ashx?M=F&ID=36");
        return new Response("%PDF-1.7");
    });
    await collect(page, { "26-0270": 10 }, folder);
    assert.equal(await readFile(join(folder, "26-0270.pdf"), "utf8"), "%PDF-1.7");
    await assert.rejects(collect(page, { "26-0270": 10, "26-0271": 11 }, folder), /did not match/);
    await assert.rejects(collect(page, { "26-0272": 12, "26-0273": 13 }, folder), /403/);
    assert.deepEqual(requests, ["10", "11", "12"]);
});
