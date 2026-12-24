// The assistant's language model in the web demo: MiniCPM5 2B (Apache-2.0) with WebLLM
// (Apache-2.0) on the visitor's graphics card (WebGPU). Called from
// app/lib/src/web/web_llm_web.dart.
//
// Nothing is loaded before the visitor asks for it (`load`): then WebLLM from this site
// (web-llm.js, fetched by scripts/web/build.sh), the model from huggingface.co and its compute
// shaders from raw.githubusercontent.com. All three are pinned; what is run or parsed is also
// checked against a hash. The browser keeps the files (Cache API). What the visitor writes
// stays in this tab: no request carries it.

/** Size of the download in bytes, the same for both variants (rounded up); also in web_llm_web.dart. */
const downloadBytes = 1.44e9;

/** Context window in tokens (prompt and reply). The app plans with less (web_llm.dart). */
const contextWindow = 8192;

const shaders =
  'https://raw.githubusercontent.com/mlc-ai/binary-mlc-llm-libs/' +
  'b8abdcc3cf23f1ad9ad72c865377d246961ffdc4/web-llm-models/v0_2_87/base/';
const tokenizer = {
  'tokenizer.json': 'sha256-PgZaVYoDQYX+KZkXs5hoXB+s0BaanuoeYp6zDBcf7YE=',
};

/** The same model for graphics cards with and without 16-bit floats in shaders. */
const variants = {
  f16: {
    model:
      'https://huggingface.co/mlc-ai/MiniCPM5-2B-q4f16_1-MLC/resolve/' +
      'dde85332796a9d8c050290f0b3aae524159a3bb4/',
    model_id: 'MiniCPM5-2B-q4f16_1-MLC',
    model_lib: shaders + 'MiniCPM5-2B-q4f16_1_cs1k-webgpu.wasm',
    required_features: ['shader-f16'],
    integrity: {
      config: 'sha256-49E4EZqZfksofSaKlDjsw7QoF7+euOyxvecLyVuhSmM=',
      model_lib: 'sha256-Sm9wc+nWE2IyTxsiXG98IgCB9jBf0oz8P4wXyIeSUZo=',
      tokenizer,
    },
  },
  f32: {
    model:
      'https://huggingface.co/mlc-ai/MiniCPM5-2B-q4f32_1-MLC/resolve/' +
      '3824dc9537bfc016cd65a8899f394e66834bae83/',
    model_id: 'MiniCPM5-2B-q4f32_1-MLC',
    model_lib: shaders + 'MiniCPM5-2B-q4f32_1_cs1k-webgpu.wasm',
    integrity: {
      config: 'sha256-vs8+6GTD9p4oUkvGnTU5zUIEoF0HWbmeycrw5eWNypw=',
      model_lib: 'sha256-A+qXKeRmg8k4bC5seQaNcvOYvRBnCjFsLFI9abn4rmA=',
      tokenizer,
    },
  },
};

/** Key in the local storage: the model that is complete in the browser's cache. */
const storedKey = 'jouleon.assistantModel';

let variant = null;
let worker = null;
let engine = null;
/**
 * End the running `load` or `chat`. A terminated worker answers nothing any more, so whoever waits
 * for it has to be told.
 */
let abortLoad = null;
let abortChat = null;
/** The last request to the engine; settles, without an error, when the engine is free again. */
let lastRequest = null;

const appConfig = () => ({ model_list: [variant], cacheBackend: 'cache' });

function stored() {
  try {
    return localStorage.getItem(storedKey);
  } catch {
    return null; // Storage is blocked.
  }
}

function setStored(value) {
  try {
    if (value === null) localStorage.removeItem(storedKey);
    else localStorage.setItem(storedKey, value);
  } catch {
    // Storage is blocked: the model is offered again on the next visit.
  }
}

/** Phones and tablets, also an iPad that calls itself a Mac. */
function mobile() {
  return (
    navigator.userAgentData?.mobile === true ||
    /Android|iPhone|iPad|iPod/.test(navigator.userAgent) ||
    (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1)
  );
}

/**
 * Whether the model can run here: '' or why not ('webgpu', 'device', 'storage'), whether it is in
 * the browser's cache already (`stored`), and whether the cache has any file of it (`files`, also
 * after a download that did not end). Loads nothing.
 */
export async function check() {
  const no = (reason, files = false) => ({ reason, stored: false, files });
  if (!navigator.gpu) return no('webgpu');
  const adapter = await navigator.gpu
    .requestAdapter({ powerPreference: 'high-performance' })
    .catch(() => null);
  if (!adapter) return no('webgpu');
  // WebLLM's own minimum is lower, but then this model does not fit.
  if (adapter.limits.maxStorageBufferBindingSize < 2 ** 27 || adapter.limits.maxBufferSize < 2 ** 28) {
    return no('device');
  }
  // A phone ends the tab when the memory is short. Only Chromium says how much there is
  // (in GiB, at most 8).
  if (mobile() && !(navigator.deviceMemory >= 8)) return no('device');
  variant = adapter.features.has('shader-f16') ? variants.f16 : variants.f32;
  const files = await cachedFiles();
  if (stored() === variant.model && files.some((url) => url.endsWith('/tensor-cache.json'))) {
    return { reason: '', stored: true, files: true };
  }
  const space = await navigator.storage?.estimate?.().catch(() => null);
  // What is there of an earlier download counts as used; how much that is, is not known.
  if (!files.length && space?.quota && space.quota - (space.usage ?? 0) < 1.1 * downloadBytes) {
    return no('storage');
  }
  return no('', files.length > 0);
}

/** Addresses of the model's files that the browser has; it may drop them when space is short. */
async function cachedFiles() {
  try {
    if (!(await caches.has('webllm/model'))) return [];
    const requests = await (await caches.open('webllm/model')).keys();
    return requests.map((r) => r.url).filter((url) => url.startsWith(variant.model));
  } catch {
    return [];
  }
}

/**
 * Loads the model, from the network or from the browser's cache. `onProgress(fraction, download)`
 * is called with 0..1 of the download (`download` true) and then of the preparation: files to the
 * graphics card, then the shaders. Rejects with an `Error`; its message is 'cancelled' after
 * `cancelLoad`, and 'storage' if the browser has less space than it said (a private window).
 */
export async function load(onProgress) {
  if (engine) return;
  if (!variant) await check();
  if (!variant) throw new Error('WebGPU is not available');
  const cancelled = new Promise((_, reject) => {
    abortLoad = () => reject(new Error('cancelled'));
  });
  cancelled.catch(() => {});
  try {
    engine = await Promise.race([start(onProgress), cancelled]);
    setStored(variant.model);
    // Asks the browser to keep the files when space is short; it may say no. Firefox would ask
    // the visitor, out of the blue.
    if (!/Firefox/.test(navigator.userAgent)) navigator.storage?.persist?.().catch(() => {});
  } catch (e) {
    stop();
    if (/quota/i.test(`${e?.name} ${e?.message ?? e}`)) {
      await remove().catch(() => {}); // The part that did fit is of no use.
      throw new Error('storage');
    }
    throw e;
  } finally {
    abortLoad = null;
  }
}

async function start(onProgress) {
  const webllm = await import('./web-llm.js');
  const own = new Worker(new URL('./worker.js', import.meta.url), { type: 'module' });
  worker = own;
  const failed = new Promise((_, reject) => {
    own.onerror = (e) => reject(new Error(e.message || 'the worker did not start'));
  });
  return Promise.race([
    webllm.CreateWebWorkerMLCEngine(
      own,
      variant.model_id,
      {
        appConfig: appConfig(),
        initProgressCallback: (p) => {
          // WebLLM reports its phases in the text only.
          if (worker === own) onProgress(p.progress, p.text.startsWith('Fetching param'));
        },
        logLevel: 'WARN',
      },
      { context_window_size: contextWindow },
    ),
    failed,
  ]);
}

/** Ends a running `load`; the files that are complete stay in the cache for the next try. */
export function cancelLoad() {
  abortLoad?.();
}

/**
 * Ends the worker, which frees the memory of the graphics card. A running `load` rejects with
 * 'cancelled', a running `chat` ends with `cancelled`.
 */
export function stop() {
  abortLoad?.();
  abortChat?.();
  worker?.terminate();
  worker = null;
  lastRequest = null;
  engine = null;
}

/**
 * The model's reply to `request` = {messages, grammar, maxTokens, temperature} as JSON text:
 * {text, cancelled}. Rejects with an `Error`.
 */
export async function chat(request) {
  if (!engine) throw new Error('the model is not loaded');
  const { messages, grammar, maxTokens, temperature } = JSON.parse(request);
  let abort;
  const stopped = new Promise((resolve) => {
    abort = () => resolve(null);
  });
  abortChat = abort;
  const own = engine;
  const write = async () => {
    await lastRequest; // An interrupted reply may still be ending.
    if (engine !== own || abortChat !== abort) return null;
    const request = own.chat.completions.create({
      messages,
      temperature,
      max_tokens: maxTokens,
      response_format: { type: 'grammar', grammar },
      extra_body: { enable_thinking: false },
    });
    lastRequest = request.then(
      () => {},
      () => {},
    );
    return request;
  };
  let reply;
  try {
    reply = await Promise.race([write(), stopped]);
  } catch (e) {
    // The worker only passes the text of an error on. It may be a lost graphics device, which
    // does not come back; the next load starts a new worker, with the files from the cache.
    stop();
    throw e;
  } finally {
    if (abortChat === abort) abortChat = null;
  }
  if (reply === null) return JSON.stringify({ text: '', cancelled: true });
  const choice = reply.choices[0];
  return JSON.stringify({
    text: choice.message.content ?? '',
    cancelled: choice.finish_reason === 'abort',
  });
}

/** Ends the running `chat` with `cancelled`, and the engine's work on it soon after. */
export function interrupt() {
  if (!abortChat) return;
  abortChat();
  abortChat = null;
  // WebLLM forgets an interrupt that comes before the request has started: repeat it.
  const own = engine;
  own.interruptGenerate();
  const again = setInterval(() => own.interruptGenerate(), 200);
  const done = () => clearInterval(again);
  if (lastRequest) lastRequest.then(done);
  else done();
}

/** Deletes the model from the browser. */
export async function remove() {
  stop();
  setStored(null);
  if (!variant) return;
  const webllm = await import('./web-llm.js');
  await webllm.deleteModelAllInfoInCache(variant.model_id, appConfig());
}
