const fields = [
  "offProductBase", "offSearchBase", "usdaProxyBase", "offBarcode", "usdaFoodId",
  "offQuery", "usdaQuery", "offAppId",
];
const publicProductionHosts = [
  "openfoodfacts.org", "api.nal.usda.gov", "api.data.gov", "fdc.nal.usda.gov",
];

export function stagingSettings(value) {
  if (!value || typeof value !== "object" ||
      Object.keys(value).length !== fields.length || !fields.every((key) => typeof value[key] === "string")) {
    throw Error("Invalid staging settings");
  }
  const settings = { ...value };
  for (const key of fields.slice(0, 3)) {
    const endpoint = new URL(settings[key]);
    const hostname = endpoint.hostname.replace(/\.$/, "");
    if (endpoint.protocol !== "https:" || endpoint.username || endpoint.password ||
        endpoint.href.includes("?") || endpoint.href.includes("#") ||
        publicProductionHosts.some((host) => hostname === host || hostname.endsWith("." + host))) {
      throw Error("Use credential-free HTTPS staging URLs and a consumer-operated USDA proxy");
    }
    settings[key] = endpoint.href.replace(/\/$/, "");
  }
  if (!/^(?:\d{8}|\d{12,14})$/.test(settings.offBarcode) || !/^\d{1,12}$/.test(settings.usdaFoodId) ||
      ![settings.offQuery, settings.usdaQuery, settings.offAppId].every((text) =>
        text.trim() === text && text.length > 0 && text.length <= 100 && !/[\x00-\x1f\x7f]/.test(text))) {
    throw Error("Invalid staging fixture identifiers");
  }
  return Object.freeze(settings);
}
