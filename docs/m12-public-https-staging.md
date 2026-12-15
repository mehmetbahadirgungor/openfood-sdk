# M12.2 Zero-Cost Public HTTPS Browser Staging Blueprint

## Purpose and Scope

Full M12.2 release readiness requires verifying the packaged JavaScript/TypeScript and Dart WebAssembly SDKs from a **real public HTTPS origin** with strict `COOP`/`COEP`/`CSP`/`CORS` headers and a **server-side USDA API proxy** that enforces single-origin access without exposing API keys in browser bundles, query parameters, or client logs.

Local ephemeral-TLS verification (`scripts/test/m12-browser-staging-local.py`) already passes against the assembled combined multi-architecture Dart and npm archives in both headless Chromium and Firefox (`crossOriginIsolated: true`, zero CSP violations, zero secret leaks, HTTP `403` second-origin rejection). This document provides a **USD 0/month public staging deployment blueprint** for maintainer authorization and execution — **no public service has been deployed and no credentials have been created or exposed.**

## Architecture (USD 0 Free Tier)

| Component | Recommended Zero-Cost Service | Free Tier Limits | Role |
| --- | --- | --- | --- |
| Static Browser App (Origin A) | **GitHub Pages** (or **Cloudflare Pages**) | Free for public repos / unlimited static bandwidth on Cloudflare Pages | Hosts the exact static output of `scripts/test/m12-browser-staging.sh` |
| Excluded Origin (Origin B) | Second static origin (e.g., separate Pages preview URL or localhost/alternate hostname) | USD 0 | Proves USDA proxy rejects unauthorized `Origin` headers with HTTP `403` |
| Secure USDA Proxy | **Cloudflare Workers Free Plan** | 100,000 requests/day, 10 ms CPU/request, USD 0 with no paid upgrade required | Injects `X-Api-Key` from an encrypted server-side secret, enforces strict `Origin` allowlist, rate limits, and forwards only `GET /fdc/v1/...` to `https://api.nal.usda.gov` |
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

Replace `<IMPORTMAP_SHA256>` with the exact hash printed by `scripts/test/m12-browser-staging.sh` (currently `'sha256-ccsAzoAIKyv8XFZ3ZIiCXtN7QSGvjkEJHX3rL6kyB8U='`) and `<PROXY_ORIGIN>` with your deployed Worker origin:

```text
/*
  Cross-Origin-Opener-Policy: same-origin
  Cross-Origin-Embedder-Policy: require-corp
  Cross-Origin-Resource-Policy: same-origin
  X-Content-Type-Options: nosniff
  Referrer-Policy: no-referrer
  Content-Security-Policy: default-src 'none'; script-src 'self' 'wasm-unsafe-eval' '<IMPORTMAP_SHA256>'; connect-src 'self' https://world.openfoodfacts.net <PROXY_ORIGIN>; style-src 'self'; img-src 'none'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'
```

## Reference Cloudflare Worker USDA Proxy Blueprint

Store the USDA API key **exclusively** via `wrangler secret put USDA_API_KEY` (never in `wrangler.toml`, source control, or browser JSON):

```javascript
export default {
  async fetch(request, env) {
    const allowedOrigin = env.ALLOWED_ORIGIN; // e.g. "https://<staging-site>.pages.dev"
    const origin = request.headers.get("Origin");
    const url = new URL(request.url);

    // 1. Fail closed on missing or non-matching Origin
    if (!origin || origin !== allowedOrigin) {
      return new Response(JSON.stringify({ error: "origin_not_allowed" }), {
        status: 403,
        headers: {
          "Content-Type": "application/json",
          "Vary": "Origin",
          "Cache-Control": "no-store",
        },
      });
    }

    const corsHeaders = {
      "Access-Control-Allow-Origin": allowedOrigin,
      "Access-Control-Allow-Methods": "GET, OPTIONS",
      "Access-Control-Allow-Headers": "Accept",
      "Access-Control-Max-Age": "600",
      "Vary": "Origin",
      "Cross-Origin-Resource-Policy": "cross-origin",
      "X-Content-Type-Options": "nosniff",
    };

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders });
    }

    // 2. Allow only read-only FDC v1 lookup/search paths
    if (request.method !== "GET" || !/^\/fdc\/v1\/(food\/[0-9]+|foods\/search)$/.test(url.pathname)) {
      return new Response(JSON.stringify({ error: "route_not_allowed" }), {
        status: 404,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // 3. Reject any client-supplied api_key query param or credential header
    if (url.searchParams.has("api_key") || request.headers.has("X-Api-Key") || request.headers.has("Authorization")) {
      return new Response(JSON.stringify({ error: "client_credentials_forbidden" }), {
        status: 400,
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    // 4. Forward to USDA FoodData Central with server-side secret header only
    const upstreamUrl = new URL(url.pathname + url.search, "https://api.nal.usda.gov");
    const upstream = await fetch(upstreamUrl.toString(), {
      method: "GET",
      headers: {
        "Accept": "application/json",
        "X-Api-Key": env.USDA_API_KEY,
      },
    });

    const body = await upstream.arrayBuffer();
    return new Response(body, {
      status: upstream.status,
      headers: {
        ...corsHeaders,
        "Content-Type": upstream.headers.get("Content-Type") || "application/json",
        "Cache-Control": "private, max-age=60",
      },
    });
  },
};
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
