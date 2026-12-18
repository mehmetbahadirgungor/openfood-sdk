# M12.2 Zero-Cost Public HTTPS Browser Staging Blueprint

## Purpose and Scope

Full M12.2 release readiness requires verifying the packaged JavaScript/TypeScript and Dart WebAssembly SDKs from a **real public HTTPS origin** with strict `COOP`/`COEP`/`CSP`/`CORS` headers and a **server-side USDA API proxy** that enforces single-origin access without exposing API keys in browser bundles, query parameters, or client logs.

**M12.2 Public HTTPS Staging Status — VERIFIED & TORN DOWN (December 18, 2026 UTC, USD 0):**
Executed on Cloudflare Pages + Workers Free plan using the CI-sealed combined 6-ABI archives (`m12-combined-multiarch-49614867645`) against real Open Food Facts staging (`world.openfoodfacts.net` + `search.openfoodfacts.net`) and real USDA FoodData Central (`api.nal.usda.gov`) via an encrypted server-side `USDA_API_KEY` secret. Passed across **live Chromium (`Chrome 159.0.8154.107`)**, **live Firefox (`Firefox 162.0.1`)**, **live macOS Safari (`Safari 27.2`, GitHub Actions `macos-15` run `50238477453`)**, and **maintainer physical iPhone 15 Pro Safari** (Origin A `PASS / PASS`, Origin B `FAIL / FAIL`, `crossOriginIsolated: true`, zero CSP violations, zero client credential leaks, proxy restrictions `400`/`403`/`404`/`405`/`413`, and HTTP `429` rate limiting + window recovery). All temporary Cloudflare Worker and Pages resources were deleted immediately after verification.

## Architecture (USD 0 Free Tier)

| Component | Recommended Zero-Cost Service | Free Tier Limits | Role |
| --- | --- | --- | --- |
| Static Browser App (Origin A) | **GitHub Pages** (or **Cloudflare Pages**) | Free for public repos / unlimited static bandwidth on Cloudflare Pages | Hosts the exact static output of `scripts/test/m12-browser-staging.sh` |
| Excluded Origin (Origin B) | Second static origin (e.g., separate Pages preview URL or localhost/alternate hostname) | USD 0 | Proves USDA proxy rejects unauthorized `Origin` headers with HTTP `403` |
| Secure USDA Proxy | **Cloudflare Workers Free Plan** | 100,000 requests/day, 10 ms CPU/request, USD 0 with no paid upgrade required | Injects `X-Api-Key` from an encrypted server-side secret, enforces strict `Origin` allowlist, rate limits, and forwards only `GET /fdc/v1/food/<id>` and `POST /fdc/v1/foods/search` to `https://api.nal.usda.gov` |
| Open Food Facts Upstream | Direct browser `fetch` to OFF staging (`world.openfoodfacts.net`) or optional read-only relay | USD 0 | Tests cross-origin OFF lookup/search with `offAppId` user-agent policy |

### Why GitHub Pages Alone Is Insufficient for Custom `COOP`/`COEP`/`CSP` Headers

GitHub Pages does **not** allow setting arbitrary HTTP response headers (`Cross-Origin-Opener-Policy`, `Cross-Origin-Embedder-Policy`, `Content-Security-Policy`) on static files. To satisfy strict header enforcement at USD 0:

- **Option 1 (Recommended — Cloudflare Pages + Cloudflare Workers, USD 0):**
  - Host the static staging site on **Cloudflare Pages** using a `_headers` file that sets exact `COOP`, `COEP`, `CSP`, `X-Content-Type-Options`, and `Referrer-Policy` headers on every response.
  - Deploy the USDA proxy as a separate **Cloudflare Worker** (`workers.dev` or custom subdomain) bound to an encrypted `USDA_API_KEY` secret (`wrangler secret put USDA_API_KEY`).
- **Option 2 (Alternative — Cloudflare Worker serving both static assets and `/fdc/v1/*`, USD 0):**
  - Uses Cloudflare Workers Static Assets (Free Plan) on a single `*.workers.dev` origin for Origin A, plus a second origin (Origin B) for negative CORS verification.
- **Option 3 (Alternative — Netlify Free Tier static + Functions):**
  - Also supports `_headers` and serverless proxy functions, though Cloudflare Workers Free offers a higher daily request cap and zero cold-start latency.

## Exact Security Headers (`_headers` for Cloudflare Pages)

Replace `<IMPORTMAP_SHA256>` with the exact hash of the `<script type="importmap">` block in `index.html` and `<PROXY_ORIGIN>` with your deployed Worker origin. Note that `openfood-off` text search queries `https://search.openfoodfacts.net/search` while barcode lookup queries `https://world.openfoodfacts.net/api/v3.6/product/<code>`, so both hosts must appear in `connect-src`. Also note that `wrangler pages deploy` automatically skips directories named `node_modules/`, so copy/rename `node_modules/` to `vendor/` in the temporary deployment directory and recompute `<IMPORTMAP_SHA256>` before deploying to Cloudflare Pages:

```text
/*
  Cross-Origin-Opener-Policy: same-origin
  Cross-Origin-Embedder-Policy: require-corp
  Cross-Origin-Resource-Policy: same-origin
  X-Content-Type-Options: nosniff
  Referrer-Policy: no-referrer
  Content-Security-Policy: default-src 'none'; script-src 'self' 'wasm-unsafe-eval' '<IMPORTMAP_SHA256>'; connect-src 'self' https://world.openfoodfacts.net https://search.openfoodfacts.net <PROXY_ORIGIN>; style-src 'self'; img-src 'none'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'
```

## Reference Cloudflare Worker USDA Proxy Blueprint

Store the USDA API key **exclusively** via `wrangler secret put USDA_API_KEY` (never in `wrangler.toml`, source control, or browser JSON). `openfood-usda` uses `GET /fdc/v1/food/<id>` for detail lookups and `POST /fdc/v1/foods/search` (bounded JSON body) for searches:

```javascript
// Key security invariants enforced by the deployed USD 0 Free-plan Worker:
// 1. Fail closed with HTTP 403 when Origin is missing or !== env.ALLOWED_ORIGIN.
// 2. Allow only OPTIONS (204 CORS preflight), GET /fdc/v1/food/<1-12 digits>, and
//    POST /fdc/v1/foods/search (application/json, <= 8192 bytes); 404/405/413/415 otherwise.
// 3. Reject client-supplied api_key/apikey/token/key query params, X-Api-Key/Authorization
//    headers, or api_key JSON body fields with HTTP 400.
// 4. Enforce per-IP sliding-window rate limiting (e.g. 20 req / 30s) returning HTTP 429
//    with Retry-After and X-RateLimit-* headers (Free plan, zero paid bindings).
// 5. Inject X-Api-Key exclusively from encrypted env.USDA_API_KEY on outbound requests to
//    https://api.nal.usda.gov and never echo the secret in responses or headers.
```

## Maintainer Deployment and Verification Procedure

1. **Build the exact static site from the verified combined multi-architecture archives:**
   ```bash
   bash scripts/test/m12-browser-staging.sh \
     <verified-combined-dart-dir> \
     <verified-combined-js-dir> \
     target/m12-public-staging-site
   ```
2. **Deploy the Cloudflare Worker USDA proxy** with `ALLOWED_ORIGIN` set to Origin A and `wrangler secret put USDA_API_KEY` set to a dedicated staging key (free api.data.gov key).
3. **Deploy `target/m12-public-staging-site`** with the `_headers` file to Origin A (and optionally a second preview URL as Origin B).
4. **Execute live verification across real desktop Chrome, Firefox, macOS Safari, and physical iPhone iOS Safari:**
   - Confirm `window.crossOriginIsolated === true`.
   - Confirm zero CSP violation events in DevTools / console.
   - Confirm both **JavaScript/TypeScript** and **Dart WebAssembly** staging suites report `PASS` on Origin A for OFF and proxied USDA lookup + search.
   - Confirm browser DevTools Network tab contains **zero** `api_key` query parameters and **zero** `X-Api-Key` / `Authorization` client headers.
   - Confirm requests from **Origin B** to the USDA proxy return HTTP `403` and fail closed in both JS and Dart consumers.
5. **Tear down or restrict the temporary staging endpoints** after recording sanitized verification evidence (no API keys, account IDs, or private URLs committed).
