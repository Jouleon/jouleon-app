// End-to-end test of the web demo (v2.5.0) in Chromium or Firefox (Playwright), run by
// scripts/web/test.sh against a local server with COOP/COEP headers (scripts/web/serve.py).
//
//   node scripts/web/e2e.js http://127.0.0.1:8080/ OUT_DIR [chromium|firefox]
//
// 1. `?selftest`: waits for the `JOULEON_SELFTEST` console line, writes OUT_DIR/web-BROWSER.json
//    (compared with the native build by compare.py).
// 2. The page is cross-origin isolated (threaded WebAssembly core works).
// 3. UI: opens the buck example, which calculates (shows the native value), runs the sweep,
//    changes a value and opens the report with typed commands, exports the PDF as a download.
// 4. No request leaves the page's origin, during start or afterwards.
const playwright = require('playwright');
const fs = require('fs');
const path = require('path');

const base = process.argv[2] || 'http://127.0.0.1:8080/';
const out = process.argv[3] || '.';
const browserName = process.argv[4] || 'chromium';
const origin = new URL(base).origin;

function fail(msg) {
  console.error('FAILED: ' + msg);
  process.exit(1);
}

(async () => {
  const browser = await playwright[browserName].launch();
  console.log('browser: ' + browserName + ' ' + browser.version());
  const context = await browser.newContext({
    viewport: { width: 1400, height: 900 },
    locale: 'en-US',
    acceptDownloads: true,
  });
  const page = await context.newPage();
  const foreign = [];
  page.on('request', (r) => {
    const u = r.url();
    if (!u.startsWith(origin) && !u.startsWith('blob:') && !u.startsWith('data:')) foreign.push(u);
  });
  page.on('pageerror', (e) => console.log('pageerror: ' + e.message));

  // 1. Self test.
  const selftest = new Promise((resolve, reject) => {
    page.on('console', (m) => {
      const t = m.text();
      if (t.startsWith('JOULEON_SELFTEST ')) resolve(t.slice('JOULEON_SELFTEST '.length));
      if (t.startsWith('JOULEON_SELFTEST_FAILED')) reject(new Error(t));
    });
  });
  await page.goto(base + '?selftest');
  const json = await Promise.race([
    selftest,
    new Promise((_, rej) => setTimeout(() => rej(new Error('no self-test output in 180 s')), 180000)),
  ]).catch((e) => fail(e.message));
  const webJson = path.join(out, `web-${browserName}.json`);
  fs.writeFileSync(webJson, json);
  console.log('self test written to ' + webJson);

  // 2. Cross-origin isolation.
  if (!(await page.evaluate(() => self.crossOriginIsolated))) fail('page is not cross-origin isolated');

  // 3. UI flow through the semantics tree. The example calculates at once; its results open as a
  // tab next to the conversation.
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.getByText('Buck 48 V → 12 V with storage inductor').first().click({ timeout: 30000 });
  await page.getByText('Total losses').first().waitFor({ timeout: 60000 });
  // The UI shows the high-side loss of the native reference (8.026 W, web_reference.rs).
  await page.getByText('8.026 W').first().waitFor({ timeout: 10000 });
  // v2.11.0: the shared sweep panel starts empty; add a sweep first.
  await page.getByRole('button', { name: /^Add sweep/ }).first().click({ timeout: 30000 });
  await page.getByRole('button', { name: /^Calculate sweep/ }).first().click({ timeout: 30000 });
  await page.waitForTimeout(2000);
  await page.screenshot({ path: path.join(out, `results-${browserName}.png`) });
  // v3.5.0: typed commands work without an assistant.
  const command = async (text) => {
    const input = page.locator('textarea[data-semantics-role="text-field"][aria-label^="Command"]');
    // Flutter takes the keys over one frame after the browser has focused the field; what is
    // typed before that is lost. So: focus, two frames, type, and check the line.
    for (let attempt = 1; ; attempt++) {
      await input.click({ timeout: 30000 });
      await page.evaluate(
        () => new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r))),
      );
      await page.waitForTimeout(100);
      await page.keyboard.type(text, { delay: 20 });
      // The field itself: its label is the hint, which goes away with the first letter.
      const typed = await page.evaluate(() => document.activeElement.value ?? null);
      if (typed === text) break;
      if (attempt === 3) fail('the input line holds ' + JSON.stringify(typed) + ' instead of ' + JSON.stringify(text));
      console.log('typing again, the line held ' + JSON.stringify(typed));
      await page.keyboard.press('Control+A');
      await page.keyboard.press('Delete');
    }
    await page.keyboard.press('Enter');
  };
  await command('f_sw 400k');
  await page.getByLabel(/^Changed/).first().waitFor({ timeout: 30000 }).catch(async (e) => {
    // What the page shows instead, for the log: labels of the semantics tree and field contents.
    const shown = await page.evaluate(() => ({
      labels: [...document.querySelectorAll('flt-semantics')]
        .map((n) => n.getAttribute('aria-label') || (n.childElementCount ? '' : n.textContent))
        .filter(Boolean),
      fields: [...document.querySelectorAll('textarea, input')]
        .map((n) => [n.getAttribute('aria-label'), n.value, n === document.activeElement]),
    }));
    console.log('page after the command: ' + JSON.stringify(shown));
    await page.screenshot({ path: path.join(out, `command-${browserName}.png`) });
    throw e;
  });
  await command('/show report');
  await page.screenshot({ path: path.join(out, `report-${browserName}.png`) });
  const exportButton = page.getByRole('button', { name: /PDF/ }).first();
  const [download] = await Promise.all([
    page.waitForEvent('download', { timeout: 60000 }),
    exportButton.click(),
  ]);
  // Headless Chromium names blob downloads "download"; the file name is not checked here.
  const pdf = path.join(out, `report-${browserName}.pdf`);
  await download.saveAs(pdf);
  const head = fs.readFileSync(pdf).subarray(0, 5).toString();
  if (head !== '%PDF-') fail('the report download is not a PDF: ' + JSON.stringify(head));
  console.log('PDF report downloaded (' + fs.statSync(pdf).size + ' bytes)');

  // 4. Nothing loaded from elsewhere.
  if (foreign.length) fail('requests outside ' + origin + ':\n  ' + foreign.join('\n  '));
  console.log('no request outside ' + origin);
  // close() can hang after a download in headless Chromium; do not let it block the run.
  await Promise.race([browser.close(), new Promise((r) => setTimeout(r, 10000))]);
  process.exit(0);
})().catch((e) => fail(e.stack || String(e)));
