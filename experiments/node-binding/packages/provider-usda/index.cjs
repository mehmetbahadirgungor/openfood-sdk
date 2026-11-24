'use strict';

const path = require('node:path');

module.exports = function createUsdaProvider(core) {
  const library = path.join(__dirname, 'native', 'libpoc_native_usda.so');
  return {
    id: 'usda',
    async search(query) {
      return core.search(library, query);
    },
  };
};
