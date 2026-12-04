globalThis.reportOpenFoodSmoke = (value) => {
  const result = document.getElementById('result');
  result.textContent = value;
  fetch('/verification', { method: 'POST', body: value });
};
globalThis.addEventListener('error', (event) => {
  globalThis.reportOpenFoodSmoke(`FAIL OpenFood Dart browser runtime: ${event.message}`);
});
globalThis.addEventListener('unhandledrejection', (event) => {
  globalThis.reportOpenFoodSmoke(`FAIL OpenFood Dart browser runtime: ${event.reason}`);
});

try {
  const { ready } = await import('./pkg/openfood_bootstrap.mjs');
  await ready;
  const application = document.createElement('script');
  application.src = './main.dart.js';
  application.onerror = () => globalThis.reportOpenFoodSmoke('FAIL OpenFood Dart application load');
  document.head.append(application);
} catch (error) {
  globalThis.reportOpenFoodSmoke(`FAIL OpenFood Dart browser startup: ${error.message}`);
}
