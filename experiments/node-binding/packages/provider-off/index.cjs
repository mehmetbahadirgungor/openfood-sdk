'use strict';

const path = require('node:path');

module.exports = function createOffProvider(core) {
  const library = path.join(__dirname, 'native', 'libpoc_native_off.so');
  return {
    id: 'off',
    async search(query) {
      return core.search(library, query);
    },
  };
};
