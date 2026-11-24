'use strict';

const native = require('./native/openfood_poc.node');

module.exports = {
  search: native.search,
  callProvider: native.callProvider,
};
