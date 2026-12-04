globalThis.reportOpenFoodSmoke = (result) => fetch('/verification', {
  method: 'POST',
  body: result,
});
globalThis.addEventListener('error', (event) => {
  globalThis.reportOpenFoodSmoke(`FAIL Flutter Web runtime: ${event.message}`);
});
globalThis.addEventListener('unhandledrejection', (event) => {
  globalThis.reportOpenFoodSmoke(`FAIL Flutter Web runtime: ${event.reason}`);
});

try {
  const modules = await Promise.all([
    import('./pkg/openfood_off_bootstrap.mjs'),
    import('./pkg/openfood_usda_bootstrap.mjs'),
  ]);
  await Promise.all(modules.map(({ ready }) => ready));
  const script = document.createElement('script');
  script.src = './flutter_bootstrap.js';
  script.onerror = () => globalThis.reportOpenFoodSmoke('FAIL Flutter Web bootstrap load');
  document.head.append(script);
} catch (error) {
  globalThis.reportOpenFoodSmoke(`FAIL Flutter Web startup: ${error.message}`);
}
