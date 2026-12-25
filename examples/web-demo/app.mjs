import { initializeOpenFood, normalizeFoodJson, OpenFoodClient, per100g, per100ml, SdkError } from "openfood/browser";
import { OpenFoodFactsProvider } from "openfood-off/browser";

const sourceNames = { off: "Open Food Facts", "usda-sample": "USDA sample" };
const columns = [["energy_kcal"], ["protein"], ["fat"], ["carbohydrates", "carbohydrate_by_difference"]];
const byId = (id) => document.getElementById(id);
const form = byId("form");
const input = byId("query");
let client;
let current;

/** An application-owned provider over a bundled file. Any data source can be added this way. */
async function usdaSample() {
  const response = await fetch(new URL("./usda-sample.json", import.meta.url));
  if (!response.ok) throw new SdkError("network");
  const foods = (await response.json()).map((food) => normalizeFoodJson(JSON.stringify(food)));
  return {
    id: "usda-sample",
    capabilities: { textSearch: true },
    search({ query, pageSize }) {
      const words = query.toLowerCase().split(/\s+/).filter(Boolean);
      const matches = foods.filter(({ name }) => words.every((word) => name.toLowerCase().includes(word)));
      return { foods: matches.slice(0, pageSize), totalCount: BigInt(matches.length) };
    },
  };
}

function element(tag, text, className) {
  const node = document.createElement(tag);
  if (text !== undefined) node.textContent = text;
  if (className) node.className = className;
  return node;
}

function amountCell(set, ids) {
  const cell = element("td");
  const amount = ids.map((id) => set?.nutrients[id]).find(Boolean);
  if (amount === undefined) {
    cell.textContent = "–";
    return cell;
  }
  const unit = amount.unit.code === "kcal" ? "" : ` ${amount.unit.code}`;
  cell.append(`${Number(amount.value.toFixed(1))}${unit}`);
  const mark = { source_computed: "c", estimated: "e" }[amount.kind];
  if (mark) cell.append(" ", element("span", mark, "mark"));
  return cell;
}

function foodRow(food) {
  const set = food.nutrition && (per100g(food.nutrition) ?? per100ml(food.nutrition));
  const row = element("tr");
  const name = element("td", food.name);
  if (food.brands?.length) name.append(element("small", food.brands.map((brand) => brand.replace(/^\w\w:/, "")).join(", ")));
  const source = element("td");
  const label = sourceNames[food.identity.providerId] ?? food.identity.providerId;
  const { sourceUrl, license } = food.provenance;
  if (sourceUrl?.startsWith("https://")) {
    const link = element("a", label);
    link.href = sourceUrl;
    source.append(link);
  } else {
    source.append(label);
  }
  if (license) source.append(element("small", license));
  row.append(name, source, ...columns.map((ids) => amountCell(set, ids)));
  return row;
}

function show(result) {
  const foods = result.items.flatMap(({ primary, alternatives }) => [primary, ...alternatives]);
  byId("results").replaceChildren(...foods.map(foodRow));
  byId("table").hidden = foods.length === 0;
  byId("sources").replaceChildren(...result.providerResults.map(({ providerId, outcome }) => {
    const name = sourceNames[providerId] ?? providerId;
    if (outcome.status === "failed") return element("li", `${name}: failed (${outcome.error.code})`, "failed");
    return element("li", `${name}: ${outcome.retrievedCount} ${outcome.retrievedCount === 1 ? "record" : "records"}`);
  }));
  byId("status").textContent = foods.length === 0 ? "No foods found." : `${foods.length} ${foods.length === 1 ? "food" : "foods"} found.`;
}

async function run(query) {
  current?.abort();
  const controller = current = new AbortController();
  input.value = query;
  byId("status").textContent = "Searching…";
  const options = { profile: "nutrition", signal: controller.signal };
  try {
    const barcode = query.replace(/[\s-]/g, "");
    const result = /^(\d{8}|\d{12,14})$/.test(barcode)
      ? await client.getByBarcode(barcode, options)
      : await client.search(query, { ...options, pageSize: 8 });
    if (controller === current) show(result);
  } catch (error) {
    if (controller !== current) return;
    byId("table").hidden = true;
    byId("sources").replaceChildren();
    const code = error instanceof SdkError ? error.code : "unknown";
    byId("status").textContent = code === "invalid_request"
      ? "That is not a valid food name or barcode."
      : `The search failed (${code}). Try again in a moment.`;
  }
}

function open(query) {
  const url = new URL(location.href);
  url.searchParams.set("q", query);
  history.replaceState(null, "", url);
  return run(query);
}

form.addEventListener("submit", (event) => {
  event.preventDefault();
  const query = input.value.trim();
  if (query && client) open(query);
});
for (const button of document.querySelectorAll("[data-query]")) {
  button.addEventListener("click", () => { if (client) open(button.dataset.query); });
}

try {
  await initializeOpenFood();
  const providers = await Promise.all([
    OpenFoodFactsProvider.create({ userAgent: "OpenFoodSDKDemo/1.0 (https://github.com/mehmetbahadirgungor/openfood-sdk)" }),
    usdaSample(),
  ]);
  client = new OpenFoodClient({ providers });
  byId("submit").disabled = false;
  byId("status").textContent = "Ready.";
  const query = new URL(location.href).searchParams.get("q")?.trim();
  if (query) await run(query.slice(0, 100));
} catch {
  byId("status").textContent = "The demo could not start. It needs a recent browser with WebAssembly.";
}
