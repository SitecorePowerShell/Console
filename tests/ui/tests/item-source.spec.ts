import { test, expect, Page } from "@playwright/test";
import {
  loadTestSites,
  authStatePath,
  refreshSitecoreSession,
} from "./sitecore-login";
import * as fs from "fs";
import * as path from "path";

const sites = loadTestSites();
// Match Done! as its own output line; the console also echoes the script text, which contains it.
const DONE_LINE = /^Done!\s*$/m;
const itemSourceScript = fs.readFileSync(
  path.join(__dirname, "item-source.ps1"),
  "utf-8"
);

// Resource files came in Sitecore 10.1, the API that says which source holds an item in 10.3
function expectedSources(major: number, minor: number) {
  const v = major * 100 + minor;
  if (v < 1001) return { created: "Database", stock: "Database" };
  if (v < 1003) return { created: "Unknown", stock: "Unknown" };
  return { created: "Database", stock: "Resource" };
}

async function waitForConsoleReady(page: Page) {
  await page.waitForFunction(
    () => {
      const jq = (window as any).jQuery;
      if (!jq) return false;
      const t = jq("#terminal");
      if (!t.length) return false;
      const term = t.terminal();
      return term && !term.paused();
    },
    { timeout: 60_000 }
  );
}

for (const site of sites) {
  test.describe(`ItemSource - ${site.url}`, () => {
    test.use({ storageState: authStatePath(site) });

    test.afterAll(async ({ browser }) => {
      const context = await browser.newContext({
        ignoreHTTPSErrors: true,
        storageState: authStatePath(site),
      });
      const page = await context.newPage();
      await refreshSitecoreSession(page, site);
      await page.close();
      await context.close();
    });

    test("reports where the item is stored", async ({ page }) => {
      test.setTimeout(150_000);
      await page.goto(
        `${site.url}/sitecore/shell/applications/powershell/powershell-console`,
        { waitUntil: "domcontentloaded" }
      );
      await waitForConsoleReady(page);
      await page.evaluate((s) => {
        (window as any).jQuery("#terminal").terminal().exec(s);
      }, itemSourceScript);

      await expect(page.locator(".terminal-output")).toContainText(DONE_LINE, {
        useInnerText: true,
        timeout: 120_000,
      });

      const output = await page.locator(".terminal-output").innerText();
      const version = output.match(/^Sitecore:\s+(\d+)\.(\d+)/m);
      expect(version, "Sitecore version line").not.toBeNull();
      const [major, minor] = [Number(version![1]), Number(version![2])];
      const expected = expectedSources(major, minor);
      expect(output).toMatch(new RegExp(`Created:\\s+${expected.created}`));
      expect(output).toMatch(new RegExp(`Template:\\s+${expected.stock}`));
      expect(output).toMatch(new RegExp(`Initialized:\\s+${expected.stock}`));
      expect(output).not.toMatch(/\[\[;/);
    });
  });
}
