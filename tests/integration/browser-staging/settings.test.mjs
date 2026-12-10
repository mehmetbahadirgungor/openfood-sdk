import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { stagingSettings } from "./settings.mjs";

const fixture = JSON.parse(readFileSync(new URL("./staging-settings.example.json", import.meta.url)));
test("accepts only the public staging parameters", () => {
  assert.equal(stagingSettings(fixture).usdaProxyBase, fixture.usdaProxyBase);
  assert.throws(() => stagingSettings({ ...fixture, apiKey: "placeholder" }));
});
test("rejects credentials, query strings, direct provider production URLs and HTTP", () => {
  for (const endpoint of [
    "https://username:password@example.invalid/fdc/v1",
    "https://pk@example.invalid/fdc/v1",
    "https://example.invalid/fdc/v1?api_key=placeholder",
    "https://example.invalid/fdc/v1#token",
    "https://api.nal.usda.gov/fdc/v1",
    "https://api.nal.usda.gov./fdc/v1",
    "https://world.openfoodfacts.org",
    "http://example.invalid/fdc/v1",
  ]) {
    assert.throws(() => stagingSettings({ ...fixture, usdaProxyBase: endpoint }));
  }
});
