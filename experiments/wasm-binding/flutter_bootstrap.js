{{flutter_js}}
{{flutter_build_config}}

const rustLoader = document.createElement('script');
const assetBase = globalThis.openfoodWasmAssetBase ?? document.baseURI;
const rustScript = new URL('pkg/rust_lib_openfood_binding_poc.js', assetBase);
if (rustScript.origin !== location.origin) rustLoader.crossOrigin = 'anonymous';
globalThis.openfoodRustWorkerUrl = rustScript.href.replaceAll("'", '%27');
rustLoader.src = rustScript.href;
rustLoader.onerror = () => console.error('FAIL browser Flutter/WASM runtime: Rust loader failed');
rustLoader.onload = async () => {
  try {
    // wasm-bindgen's no-modules output declares a global lexical binding.
    // Publish it as a property for FRB's generated Dart JS interop.
    globalThis.wasm_bindgen = wasm_bindgen;
    await globalThis.wasm_bindgen(
      new URL('rust_lib_openfood_binding_poc_bg.wasm', rustScript).href,
    );
    await _flutter.loader.load();
  } catch (error) {
    console.error('FAIL browser Flutter/WASM runtime: ' + error);
  }
};
document.head.append(rustLoader);
