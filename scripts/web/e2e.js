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
// 4. The browser asks before the page with the changed project is left. In a second page the
//    example "Controlled buck" opens with its schematic and is calculated, and the plot page has
//    the curves of that run.
// 5. The assistant, with a scripted language model in place of WebLLM (CI has no graphics card):
//    a question loads the model after a click, and its tool call opens a project. Before that
//    assistant.js alone: cancelled, deleted and failed loads and replies.
// 6. No request leaves the page's origin, during start or afterwards.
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

/**
 * Stands in for web-llm.js: the engine calls a tool and then answers. With `scripted.load` or
 * `scripted.chat` set, that step hangs ('hang', as after a terminated worker) or fails with a
 * text, which is how WebLLM passes errors on.
 */
const scriptedWebLlm = `
  let turn = 0;
  const step = async (name) => {
    const s = globalThis.scripted?.[name];
    if (s === 'hang') await new Promise(() => {});
    if (s) throw s;
  };
  export class WebWorkerMLCEngineHandler {
    onmessage() {}
  }
  export async function deleteModelAllInfoInCache() {}
  export async function CreateWebWorkerMLCEngine(worker, model, { initProgressCallback }) {
    initProgressCallback({ progress: 0.5, text: 'Fetching param cache' });
    await step('load');
    return {
      interruptGenerate() {},
      chat: { completions: { create: async (r) => {
        await step('chat');
        if (r.response_format.type !== 'grammar' || r.messages[0].role !== 'system') {
          throw new Error('unexpected request');
        }
        const content = turn++ === 0
          ? '{"tool": "app_new_project", "arguments": {"template": "buck"}}'
          : '{"answer": "The project is open."}';
        return { choices: [{ message: { content }, finish_reason: 'stop' }] };
      } } },
    };
  }
`;

/** assistant.js alone: nothing that waits for the model may wait for ever. */
async function checkAssistantModule(page) {
  const result = await page.evaluate(async () => {
    const m = await import('./webllm/assistant.js');
    const late = (p) =>
      Promise.race([p, new Promise((r) => setTimeout(() => r('still waiting'), 5000))]);
    const outcome = (p) => late(p.then((v) => v ?? 'done', (e) => 'error: ' + (e?.message ?? e)));
    const load = () => outcome(m.load(() => {}));
    const request = JSON.stringify({
      messages: [{ role: 'system', content: '' }],
      grammar: 'root ::= "a"',
      maxTokens: 1,
      temperature: 0,
    });
    const soon = (f) => new Promise((r) => setTimeout(() => r(f()), 200));
    const got = {};
    globalThis.scripted = { load: 'hang' };
    let running = load();
    await soon(() => m.cancelLoad());
    got.cancelled = await running;
    running = load();
    await soon(() => m.remove());
    got.removedWhileLoading = await running;
    globalThis.scripted = { load: 'QuotaExceededError: Quota exceeded.' };
    got.noSpace = await load();
    globalThis.scripted = { chat: 'hang' };
    got.loaded = await load();
    running = outcome(m.chat(request));
    await soon(() => m.interrupt());
    got.interrupted = await running;
    running = outcome(m.chat(request));
    await soon(() => m.remove());
    got.removedWhileWriting = await running;
    globalThis.scripted = { chat: 'Error: device lost' };
    await load();
    got.failed = await outcome(m.chat(request));
    // The engine is gone, so that the next load starts a new one.
    got.afterFailure = await outcome(m.chat(request));
    globalThis.scripted = undefined;
    await m.remove();
    return got;
  });
  const expected = {
    cancelled: 'error: cancelled',
    removedWhileLoading: 'error: cancelled',
    noSpace: 'error: storage',
    loaded: 'done',
    interrupted: '{"text":"","cancelled":true}',
    removedWhileWriting: '{"text":"","cancelled":true}',
    failed: 'error: Error: device lost',
    afterFailure: 'error: the model is not loaded',
  };
  for (const [k, v] of Object.entries(expected)) {
    if (result[k] !== v) fail(`assistant.js, ${k}: ${JSON.stringify(result[k])}, expected ${JSON.stringify(v)}`);
  }
}

async function assistantWithScriptedModel(browser, command) {
  const context = await browser.newContext({
    viewport: { width: 1400, height: 900 },
    locale: 'en-US',
    serviceWorkers: 'block',
  });
  await context.addInitScript(() => {
    const adapter = {
      limits: { maxStorageBufferBindingSize: 2 ** 30, maxBufferSize: 2 ** 30 },
      features: new Set(['shader-f16']),
    };
    Object.defineProperty(navigator, 'gpu', { value: { requestAdapter: async () => adapter } });
    navigator.storage.estimate = async () => ({ quota: 1e10, usage: 0 });
  });
  await context.route('**/webllm/web-llm.js', (r) =>
    r.fulfill({ contentType: 'text/javascript', body: scriptedWebLlm }),
  );
  const page = await context.newPage();
  page.on('pageerror', (e) => console.log('pageerror: ' + e.message));
  await page.goto(base);
  await page.waitForSelector('flt-semantics-placeholder', { state: 'attached', timeout: 60000 });
  await page.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page.getByRole('button', { name: 'Load model' }).waitFor({ timeout: 30000 });
  await checkAssistantModule(page);
  await page.screenshot({ path: path.join(out, `assistant-offer-${browserName}.png`) });
  await command('Create a buck converter.', page);
  await page.getByRole('button', { name: 'Load and ask' }).click({ timeout: 30000 });
  await page
    .waitForFunction(
      () =>
        [...document.querySelectorAll('flt-semantics')].some((n) =>
          (n.getAttribute('aria-label') ?? n.textContent).includes('The project is open.'),
        ),
      undefined,
      { timeout: 60000 },
    )
    .catch(async (e) => {
      await page.screenshot({ path: path.join(out, `assistant-${browserName}.png`) });
      throw e;
    });
  await page.getByText('Total losses').first().waitFor({ timeout: 60000 });
  await page.waitForTimeout(1000); // the picture follows the semantics tree
  await page.screenshot({ path: path.join(out, `assistant-${browserName}.png`) });
  await context.close();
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
  context.on('request', (r) => {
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
  const command = async (text, page) => {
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
  await command('f_sw 400k', page);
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
  await command('/show report', page);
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

  // 4. Unsaved changes: the browser asks; staying keeps the page.
  const asked = page.waitForEvent('dialog', { timeout: 30000 });
  await page.close({ runBeforeUnload: true });
  const dialog = await asked;
  if (dialog.type() !== 'beforeunload') fail('a ' + dialog.type() + ' dialog instead of beforeunload');
  await dialog.dismiss();
  console.log('the browser asks before unsaved changes are lost');

  // Schematic and plot: the example is an own circuit, so its schematic opens by itself, and it
  // is calculated right away.
  const page2 = await context.newPage();
  page2.on('pageerror', (e) => console.log('pageerror: ' + e.message));
  await page2.bringToFront();
  await page2.goto(base);
  await page2.waitForSelector('flt-semantics-placeholder', { state: 'attached', timeout: 60000 });
  await page2.evaluate(() => document.querySelector('flt-semantics-placeholder')?.click());
  await page2.getByText('Controlled buck 48 V → 12 V').first().click({ timeout: 30000 });
  // Flutter puts the text of a group into its aria-label, that of a leaf into the element.
  const shown = (text) =>
    page2.waitForFunction(
      (t) =>
        [...document.querySelectorAll('flt-semantics')].some((n) =>
          (n.getAttribute('aria-label') ?? n.textContent).includes(t),
        ),
      text,
      { timeout: 60000 },
    );
  await shown('Schematic of the project');
  await shown('Highest T_j: HS');
  await page2.waitForTimeout(1000); // the picture follows the semantics tree
  await page2.screenshot({ path: path.join(out, `schematic-${browserName}.png`) });
  await command('/show plot', page2);
  // The curve of the inductor current is a pane of its own.
  await shown('I(L)');
  await page2.waitForTimeout(1000);
  await page2.screenshot({ path: path.join(out, `plot-${browserName}.png`) });
  console.log('schematic and plot of the controlled buck shown');

  // 5. The assistant with a scripted model in place of WebLLM: assistant.js, the Dart side and the
  // Rust loop are the real ones. The page's service worker would hide its files from the route.
  if (process.env.JOULEON_WEB_PAGES !== '1') {
    await assistantWithScriptedModel(browser, command);
    console.log('assistant: a question loaded the model and opened a project');
  }

  // 6. Nothing loaded from elsewhere.
  if (foreign.length) fail('requests outside ' + origin + ':\n  ' + foreign.join('\n  '));
  console.log('no request outside ' + origin);
  // close() can hang after a download in headless Chromium; do not let it block the run.
  await Promise.race([browser.close(), new Promise((r) => setTimeout(r, 10000))]);
  process.exit(0);
})().catch((e) => fail(e.stack || String(e)));
