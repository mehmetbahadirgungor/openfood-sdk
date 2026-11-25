const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const { createServer } = require('node:http');
const { readFile } = require('node:fs/promises');
const { resolve, sep } = require('node:path');
const { chromium, firefox } = require('playwright-core');

const root = resolve(process.argv[2]);
const direct = process.argv[3] === 'direct';
const useAssetOrigin = !direct && process.env.POC_CROSS_ORIGIN_ASSETS === '1';
const browserName = process.env.POC_BROWSER || 'chromium';
const base = process.env.POC_BASE_HREF || '/';
assert.match(base, /^\/(?:[a-zA-Z0-9_-]+\/)*$/);
assert(['chromium', 'firefox'].includes(browserName));
const resultPattern = direct ? /^(PASS|FAIL) direct browser wasm-bindgen TypeScript runtime/
  : /^(PASS|FAIL).*browser Flutter\/WASM runtime/;
const wasmPattern = direct ? /openfood_poc_browser_bg\.wasm$/ : /rust_lib_.*\.wasm$/;
const mime = { html: 'text/html', js: 'text/javascript', wasm: 'application/wasm',
  json: 'application/json', css: 'text/css' };

let appOrigin;
let fixtureOrigin;
let assetOrigin;
const assets = createServer(async (request, response) => {
  const pathname = new URL(request.url, 'http://localhost').pathname;
  if (!/^\/pkg\/rust_lib_[a-z_]+(?:\.js|_bg\.wasm)$/.test(pathname)) {
    return response.writeHead(404).end();
  }
  try {
    const data = await readFile(resolve(root, pathname.slice(1)));
    response.writeHead(200, {
      'Content-Type': mime[pathname.split('.').pop()],
      'Access-Control-Allow-Origin': appOrigin,
      'Cross-Origin-Resource-Policy': 'cross-origin',
    }).end(data);
  } catch {
    response.writeHead(404).end();
  }
});
const fixtures = createServer((request, response) => {
  const headers = { 'Content-Type': 'text/plain' };
  if (request.url === '/allowed') headers['Access-Control-Allow-Origin'] = appOrigin;
  response.writeHead(200, headers).end('cross-origin apple');
});

function listen(server) {
  return new Promise((resolve, reject) => server.listen(0, '127.0.0.1', resolve).on('error', reject));
}

const server = createServer(async (request, response) => {
  const pathname = new URL(request.url, 'http://localhost').pathname;
  if (!pathname.startsWith(base)) return response.writeHead(404).end();
  const relative = pathname.slice(base.length);
  const path = resolve(root, relative || 'index.html');
  try {
    if (!path.startsWith(root + sep)) throw new Error('Outside bundle');
    const data = await readFile(path);
    const headers = {
      'Content-Type': mime[path.split('.').pop()] || 'application/octet-stream',
      'Cross-Origin-Opener-Policy': 'same-origin',
      'Cross-Origin-Embedder-Policy': 'require-corp',
    };
    if (direct && path.endsWith('/index.html')) {
      const map = /<script type="importmap">([\s\S]*?)<\/script>/.exec(data.toString())[1];
      const hash = createHash('sha256').update(map).digest('base64');
      headers['Content-Security-Policy'] =
        `default-src 'none'; script-src 'self' 'wasm-unsafe-eval' 'sha256-${hash}'; connect-src 'self' ${fixtureOrigin}`;
    }
    if (!direct) {
      const allowedAssets = assetOrigin ? ` ${assetOrigin}` : '';
      headers['Content-Security-Policy'] =
        `default-src 'self'; script-src 'self' 'wasm-unsafe-eval'${allowedAssets}; ` +
        `connect-src 'self'${allowedAssets}; worker-src 'self' blob: data:; ` +
        "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:";
    }
    response.writeHead(200, headers);
    response.end(data);
  } catch {
    response.writeHead(404).end();
  }
});

async function main() {
  await listen(server);
  appOrigin = 'http://127.0.0.1:' + server.address().port;
  if (direct) {
    await listen(fixtures);
    fixtureOrigin = 'http://127.0.0.1:' + fixtures.address().port;
  }
  if (useAssetOrigin) {
    await listen(assets);
    assetOrigin = 'http://127.0.0.1:' + assets.address().port;
  }
  const args = ['--disable-dev-shm-usage', '--js-flags=--expose-gc'];
  const browser = browserName === 'firefox' ? await firefox.launch() : await chromium.launch({
    executablePath: process.env.CHROMIUM || '/usr/bin/chromium',
    args,
  });
  try {
    const page = await browser.newPage();
    const errors = [];
    const markers = new Set();
    const externalRequests = [];
    if (!direct) {
      await page.addInitScript(assetBase => {
        if (assetBase) globalThis.openfoodWasmAssetBase = assetBase;
        let reference;
        globalThis.openfoodLifetimeEnabled = typeof globalThis.gc === 'function';
        globalThis.openfoodLifetimeToken = () => {
          const token = { prefix: 'tracked' };
          reference = new WeakRef(token);
          return token;
        };
        globalThis.openfoodLifetimeRead = token => token.prefix;
        globalThis.openfoodLifetimeReleased = async () => {
          for (let attempt = 0; attempt < 50; attempt++) {
            await new Promise(resolve => setTimeout(resolve, 0));
            globalThis.gc();
            if (reference.deref() === undefined) return true;
          }
          return false;
        };
      }, assetOrigin);
      page.on('request', request => {
        if (/^https?:/.test(request.url()) && new URL(request.url()).origin !== appOrigin) {
          externalRequests.push(request.url());
        }
      });
    }
    page.on('pageerror', error => errors.push(error.message));
    const result = new Promise(resolve => page.on('console', message => {
      const value = message.text();
      if (resultPattern.test(value)) resolve(value);
      if (value.startsWith('PASS FRB') || value.startsWith('PASS WASM callback')) {
        markers.add(value);
        console.log(value);
      }
      if (message.type() === 'error') console.error(value);
    }));
    const wasm = page.waitForResponse(response =>
      response.ok() && wasmPattern.test(new URL(response.url()).pathname));
    const url = new URL(base, appOrigin);
    if (direct) url.searchParams.set('fixtureOrigin', fixtureOrigin);
    await page.goto(url.toString(), { waitUntil: 'domcontentloaded' });
    assert(await page.evaluate(() => crossOriginIsolated));
    const response = await wasm;
    assert.equal(response.headers()['content-type'], 'application/wasm');
    const bytes = await response.body();
    assert.equal(bytes.subarray(0, 4).toString('hex'), '0061736d');
    const status = await result;
    assert.match(status, /^PASS/);
    assert.deepEqual(errors, []);
    if (assetOrigin) {
      assert.equal(new URL(response.url()).origin, assetOrigin);
      assert(externalRequests.length >= 2);
      assert(externalRequests.every(url => new URL(url).origin === assetOrigin));
      console.log('PASS FRB deployed Rust assets on a separate CORS/CORP origin');
    } else {
      assert.deepEqual(externalRequests, []);
    }
    if (!direct) {
      const workers = await Promise.all(page.workers().map(worker =>
        worker.evaluate(() => typeof wasm_bindgen === 'function')
          .catch(() => false)));
      assert(workers.filter(Boolean).length >= 2, 'FRB Web worker pool was not initialized');
      console.log('PASS FRB Web initialized its Rust module in at least two browser workers');
    }
    if (browserName === 'chromium') {
      assert(markers.has(direct ? 'PASS WASM callback state became collectible'
        : 'PASS FRB browser removed callback state became collectible'));
    }
    console.log(status, '|', browserName, browser.version(), '| Rust WASM bytes:', bytes.length);
  } finally {
    await browser.close();
  }
}

const timeout = setTimeout(() => {
  console.error('Browser did not report its acceptance result within 60 seconds');
  process.exit(1);
}, 60000);
main().catch(error => {
  console.error(error);
  process.exitCode = 1;
}).finally(() => {
  clearTimeout(timeout);
  server.close();
  fixtures.close();
  assets.close();
});
