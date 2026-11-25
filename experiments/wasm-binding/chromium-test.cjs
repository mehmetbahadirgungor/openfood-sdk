const assert = require('node:assert/strict');
const { createServer } = require('node:http');
const { readFile } = require('node:fs/promises');
const { resolve, sep } = require('node:path');
const { chromium } = require('playwright-core');

const root = resolve(process.argv[2]);
const direct = process.argv[3] === 'direct';
const resultPattern = direct ? /^(PASS|FAIL) direct browser wasm-bindgen TypeScript runtime/
  : /^(PASS|FAIL).*browser Flutter\/WASM runtime/;
const wasmPattern = direct ? /openfood_poc_browser_bg\.wasm$/ : /rust_lib_.*\.wasm$/;
const mime = { html: 'text/html', js: 'text/javascript', wasm: 'application/wasm',
  json: 'application/json', css: 'text/css' };

const server = createServer(async (request, response) => {
  const relative = new URL(request.url, 'http://localhost').pathname.slice(1);
  const path = resolve(root, relative || 'index.html');
  try {
    if (!path.startsWith(root + sep)) throw new Error('Outside bundle');
    const data = await readFile(path);
    response.writeHead(200, {
      'Content-Type': mime[path.split('.').pop()] || 'application/octet-stream',
      'Cross-Origin-Opener-Policy': 'same-origin',
      'Cross-Origin-Embedder-Policy': 'require-corp',
    });
    response.end(data);
  } catch {
    response.writeHead(404).end();
  }
});

async function main() {
  await new Promise((resolve, reject) => server.listen(0, '127.0.0.1', resolve).on('error', reject));
  const browser = await chromium.launch({ executablePath: process.env.CHROMIUM || '/usr/bin/chromium',
    args: ['--disable-dev-shm-usage'] });
  try {
    const page = await browser.newPage();
    const errors = [];
    page.on('pageerror', error => errors.push(error.message));
    const result = new Promise(resolve => page.on('console', message => {
      const value = message.text();
      if (resultPattern.test(value)) resolve(value);
      if (message.type() === 'error') console.error(value);
    }));
    const wasm = page.waitForResponse(response =>
      response.ok() && wasmPattern.test(new URL(response.url()).pathname));
    await page.goto('http://127.0.0.1:' + server.address().port, { waitUntil: 'domcontentloaded' });
    assert(await page.evaluate(() => crossOriginIsolated));
    const response = await wasm;
    assert.equal(response.headers()['content-type'], 'application/wasm');
    const bytes = await response.body();
    assert.equal(bytes.subarray(0, 4).toString('hex'), '0061736d');
    const status = await result;
    assert.match(status, /^PASS/);
    assert.deepEqual(errors, []);
    console.log(status, '| Rust WASM bytes:', bytes.length);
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
});
