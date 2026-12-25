# Browser demo

**Live at <https://mehmetbahadirgungor.github.io/openfood-sdk/>.**

A static page that searches two sources with one call: live Open Food Facts data
and a small offline USDA FoodData Central sample. Everything runs in the browser
with WebAssembly, so it needs no backend and no API key.

The USDA sample is a custom `FoodProvider` over `usda-sample.json`, which shows how
to add your own data. The live USDA API needs a private key, so browser apps have
to call it through their own HTTPS proxy.

## Run

You need Node.js 22 or newer with npm, and Python for the local web server. The
script downloads the published npm packages and writes a static site:

```bash
bash examples/web-demo/build.sh demo-site
python3 -m http.server --directory demo-site 8080
```

Open <http://localhost:8080>. Add a query to the address to share a search, such
as `?q=oats` or `?q=3017620422003`.

The output directory can be hosted on any static host. The live demo is the output of
this script, published on the `gh-pages` branch. It does not update automatically.

## Data

- Open Food Facts data is available under the
  [ODbL](https://opendatacommons.org/licenses/odbl/1-0/). Searches go from the
  visitor's browser to Open Food Facts, subject to its rate limits.
- `usda-sample.json` holds 20 SR Legacy foods with 8 nutrients each, retrieved from
  [FoodData Central](https://fdc.nal.usda.gov) through this SDK on 2026-12-25 (CC0).
