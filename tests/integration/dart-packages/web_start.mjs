globalThis.reportOpenFoodSmoke = (result) => {
  document.getElementById('result').textContent = result;
  fetch('/verification', { method: 'POST', body: result });
};
globalThis.addEventListener('error', (event) => {
  globalThis.reportOpenFoodSmoke(`FAIL Dart Web archive runtime: ${event.message}`);
});
globalThis.addEventListener('unhandledrejection', (event) => {
  globalThis.reportOpenFoodSmoke(`FAIL Dart Web archive runtime: ${event.reason}`);
});

async function fixture(path) {
  const response = await fetch(path);
  if (!response.ok) throw new Error('Could not load the local provider fixture');
  return response.text();
}

try {
  const [product, foundation] = await Promise.all([
    fixture('./product.json'),
    fixture('./foundation-detail.json'),
  ]);
  let pending;
  let aborted;
  globalThis.openfoodFixtureRequestPending = new Promise((resolve) => { pending = resolve; });
  globalThis.openfoodFixtureRequestAborted = new Promise((resolve) => { aborted = resolve; });
  const localFetch = globalThis.fetch.bind(globalThis);
  globalThis.fetch = (input, init) => {
    const url = new URL(input instanceof Request ? input.url : input, document.baseURI);
    if (url.hostname === 'products.fixture.example') {
      return Promise.resolve(new Response(product, { headers: { 'Content-Type': 'application/json' } }));
    }
    if (url.hostname === 'usda.fixture.example') {
      if (url.pathname.endsWith('/food/90002')) {
        const signal = init?.signal ?? input.signal;
        return new Promise((_, reject) => {
          signal.addEventListener('abort', () => {
            aborted();
            reject(new DOMException('Fixture request aborted', 'AbortError'));
          }, { once: true });
          pending();
        });
      }
      return Promise.resolve(new Response(foundation, { headers: { 'Content-Type': 'application/json' } }));
    }
    return localFetch(input, init);
  };
  globalThis.openfoodFixtureLoadUsda = async () => {
    const { ready } = await import('./pkg/openfood_usda_bootstrap.mjs');
    await ready;
  };
  const [{ ready: coreReady }, { ready: offReady }] = await Promise.all([
    import('./pkg/openfood_bootstrap.mjs'),
    import('./pkg/openfood_off_bootstrap.mjs'),
  ]);
  await Promise.all([coreReady, offReady]);
  const app = document.createElement('script');
  app.src = './main.dart.js';
  app.onerror = () => globalThis.reportOpenFoodSmoke('FAIL Dart Web archive app load');
  document.head.append(app);
} catch (error) {
  globalThis.reportOpenFoodSmoke(`FAIL Dart Web archive startup: ${error.message}`);
}
