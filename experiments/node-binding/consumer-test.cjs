'use strict';

const core = require('openfood-poc-core');
const createOffProvider = require('openfood-poc-provider-off');
const createUsdaProvider = require('openfood-poc-provider-usda');

function check(condition, message) {
  if (!condition) throw new Error(message);
}

async function main() {
  const off = createOffProvider(core);
  const usda = createUsdaProvider(core);
  const values = await Promise.all([
    off.search('apple'),
    usda.search('süt'),
    off.search(''),
  ]);
  check(values.join('|') === 'off:apple|usda:süt|off:', `Unexpected results: ${values}`);

  const custom = await core.callProvider(async (query) => {
    await new Promise((resolve) => setTimeout(resolve, 2));
    return `custom:${query}`;
  }, 'pear');
  check(custom === 'custom:pear', `Custom Promise result mismatch: ${custom}`);

  let nativeError;
  try {
    await off.search('x'.repeat(4097));
  } catch (error) {
    nativeError = error;
  }
  check(nativeError?.code === 'ERR_OPENFOOD_PROVIDER', `Error was not mapped: ${nativeError}`);
  console.log('PASS Node-API C ABI baseline: npm packages, Promise API, separate providers, errors');
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
