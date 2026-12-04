{{flutter_js}}
{{flutter_build_config}}

import('./pkg/openfood_bootstrap.mjs')
  .then(({ ready }) => ready)
  .then(() => _flutter.loader.load())
  .catch(() => {
    document.body.textContent = 'Could not open the OpenFood library.';
  });
